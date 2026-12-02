"""Query tests for the moderation queue (app/sql/moderation/).

Every test builds the users, places and submissions it needs; the test
transaction is rolled back afterwards. Other pending items may exist in the
database, so the queue tests look only at the rows the test created.
"""
from __future__ import annotations

import datetime as dt

import psycopg.errors as pg
import pytest

from app import db
from tests.helpers import (add_name, log_entries, make_bare_place, make_neighbourhood,
                           make_place, make_place_type, make_submission, make_user,
                           merge_places, rejected, review_place, review_submission, unique)


@pytest.fixture
def world(conn):
    """A contributor, a curator, a neighbourhood, a type and one approved place."""
    curator = make_user(conn, "curator")
    neighbourhood = make_neighbourhood(conn, name=unique("Ulus"), district="Altındağ")
    place_type = make_place_type(conn, name=unique("Cinema"))
    approved_name = unique("Ulus Sineması")
    return {
        "contributor": make_user(conn),
        "curator": curator,
        "neighbourhood": neighbourhood,
        "place_type": place_type,
        "approved_name": approved_name,
        "approved_place": make_place(conn, approved_name, neighbourhood, place_type,
                                     reviewer_id=curator, exact=("1950-01-01", "1985-01-01")),
    }


def username(conn, user_id) -> str:
    return db.fetch_one("users/get_user_by_id", conn=conn, user_id=user_id)["username"]


# Rows made in one test share now() as their creation time; these move one
# into the past so that age and oldest-first order can be tested.
def backdate_submission(conn, submission_id, days) -> None:
    conn.execute("UPDATE submission SET submitted_at = now() - make_interval(days => %s) "
                 "WHERE submission_id = %s", (days, submission_id))


def backdate_place(conn, place_id, days) -> None:
    conn.execute("UPDATE place SET created_at = now() - make_interval(days => %s) "
                 "WHERE place_id = %s", (days, place_id))


def pending_submissions(conn, ids, kind=None) -> list[dict]:
    """The queue rows for the given submissions only, in the order the query returned them."""
    rows = db.fetch_all("moderation/list_pending_submissions", conn=conn, kind=kind)
    return [r for r in rows if r["submission_id"] in set(ids)]


def pending_places(conn, ids) -> list[dict]:
    rows = db.fetch_all("moderation/list_pending_places", conn=conn)
    return [r for r in rows if r["place_id"] in set(ids)]


def decide_submission(conn, submission_id, decision, reviewer_id, note=None) -> dict | None:
    return db.fetch_one("moderation/review_submission", conn=conn, submission_id=submission_id,
                        decision=decision, reviewer_id=reviewer_id, note=note)


def decide_place(conn, place_id, decision, reviewer_id) -> dict | None:
    return db.fetch_one("moderation/review_place", conn=conn, place_id=place_id,
                        decision=decision, reviewer_id=reviewer_id)


def counts(conn) -> dict:
    return db.fetch_one("moderation/queue_counts", conn=conn)


# --- list_pending_submissions ------------------------------------------------------

def test_list_pending_submissions_shows_only_pending_submissions(conn, world):
    pending = make_submission(conn, world["contributor"], [world["approved_place"]],
                              kind="oral_account", title="Queue for the matinee",
                              body="We queued for hours.")
    approved = make_submission(conn, world["contributor"], reviewer_id=world["curator"])
    refused = make_submission(conn, world["contributor"], reviewer_id=world["curator"],
                              decision="rejected")

    rows = pending_submissions(conn, [pending, approved, refused])

    assert [r["submission_id"] for r in rows] == [pending]
    row = rows[0]
    assert list(row) == ["submission_id", "kind", "title", "body", "file_path",
                         "source_date_earliest", "source_date_latest", "submitted_at", "age",
                         "submitter_username", "places"]
    assert row["kind"] == "oral_account"
    assert row["title"] == "Queue for the matinee"
    assert row["body"] == "We queued for hours."
    assert row["submitter_username"] == username(conn, world["contributor"])
    assert isinstance(row["age"], dt.timedelta) and row["age"] >= dt.timedelta(0)


def test_list_pending_submissions_is_oldest_first_with_age(conn, world):
    first = make_submission(conn, world["contributor"])
    second = make_submission(conn, world["contributor"])
    oldest = make_submission(conn, world["contributor"])
    backdate_submission(conn, oldest, days=10)
    backdate_submission(conn, first, days=5)

    rows = pending_submissions(conn, [first, second, oldest])

    assert [r["submission_id"] for r in rows] == [oldest, first, second]
    assert rows[0]["age"] >= dt.timedelta(days=10)
    assert dt.timedelta(days=5) <= rows[1]["age"] < dt.timedelta(days=6)


def test_list_pending_submissions_filters_by_kind(conn, world):
    memory = make_submission(conn, world["contributor"], kind="memory")
    photo = make_submission(conn, world["contributor"], kind="photo")
    clipping = make_submission(conn, world["contributor"], kind="newspaper_clipping")
    mine = [memory, photo, clipping]

    only_photos = db.fetch_all("moderation/list_pending_submissions", conn=conn, kind="photo")

    assert {r["kind"] for r in only_photos} == {"photo"}
    assert [r["submission_id"] for r in only_photos if r["submission_id"] in mine] == [photo]
    assert [r["submission_id"] for r in pending_submissions(conn, mine, kind=None)] == mine


def test_list_pending_submissions_lists_linked_places_by_current_name(conn, world):
    renamed = make_place(conn, "Yeni Sinema", world["neighbourhood"], world["place_type"],
                         exact=("1970-01-01", None))
    add_name(conn, renamed, "Eski Sinema", exact=("1950-01-01", "1970-01-01"))
    linked = make_submission(conn, world["contributor"], [renamed, world["approved_place"]])
    unlinked = make_submission(conn, world["contributor"])

    rows = {r["submission_id"]: r for r in pending_submissions(conn, [linked, unlinked])}

    # ordered by name: 'Ulus Sineması_…' sorts before 'Yeni Sinema'
    assert rows[linked]["places"] == [
        {"place_id": world["approved_place"], "name": world["approved_name"],
         "review_status": "approved"},
        {"place_id": renamed, "name": "Yeni Sinema", "review_status": "pending"},
    ]
    assert rows[unlinked]["places"] == []


# --- list_pending_places -----------------------------------------------------------

def test_list_pending_places_shows_active_pending_places_with_details(conn, world):
    pending = make_place(conn, "Kervansaray Pastanesi", world["neighbourhood"],
                         world["place_type"], created_by=world["contributor"],
                         start=("1955-01-01", "1959-12-31"), end=("1990-01-01", "1994-12-31"))
    refused = make_place(conn, unique("Refused place"), world["neighbourhood"],
                         world["place_type"])
    review_place(conn, refused, world["curator"], "rejected")

    rows = pending_places(conn, [pending, refused, world["approved_place"]])

    assert [r["place_id"] for r in rows] == [pending]
    row = rows[0]
    assert list(row) == ["place_id", "name", "place_type", "district", "neighbourhood",
                         "description", "created_at", "age", "creator_username",
                         "valid_period", "start_earliest", "start_latest", "end_earliest",
                         "end_latest", "is_ongoing"]
    assert row["name"] == "Kervansaray Pastanesi"
    assert row["place_type"].startswith("Cinema_")
    assert row["district"] == "Altındağ"
    assert row["neighbourhood"].startswith("Ulus_")
    assert row["creator_username"] == username(conn, world["contributor"])
    assert row["valid_period"] is None
    assert row["start_earliest"] == dt.date(1955, 1, 1)
    assert row["start_latest"] == dt.date(1959, 12, 31)
    assert row["end_earliest"] == dt.date(1990, 1, 1)
    assert row["end_latest"] == dt.date(1994, 12, 31)
    assert row["is_ongoing"] is False
    assert isinstance(row["age"], dt.timedelta)


def test_list_pending_places_shows_a_place_with_no_name_address_or_creator(conn):
    bare = make_bare_place(conn, description="Only a description so far.")

    rows = pending_places(conn, [bare])

    assert len(rows) == 1
    row = rows[0]
    assert row["name"] is None and row["place_type"] is None
    assert row["district"] is None and row["neighbourhood"] is None
    assert row["creator_username"] is None
    assert row["description"] == "Only a description so far."


def test_list_pending_places_is_oldest_first(conn, world):
    first = make_bare_place(conn)
    second = make_bare_place(conn)
    oldest = make_bare_place(conn)
    backdate_place(conn, oldest, days=30)
    backdate_place(conn, first, days=2)

    rows = pending_places(conn, [first, second, oldest])

    assert [r["place_id"] for r in rows] == [oldest, first, second]
    assert rows[0]["age"] >= dt.timedelta(days=30)


def test_a_merged_pending_place_is_not_in_the_queue(conn, world):
    duplicate = make_place(conn, unique("Ulus Sinemasi"), world["neighbourhood"],
                           world["place_type"], exact=("1950-01-01", "1985-01-01"))
    before = counts(conn)
    assert [r["place_id"] for r in pending_places(conn, [duplicate])] == [duplicate]

    merge_places(conn, duplicate, world["approved_place"], world["curator"])

    review_status = conn.execute("SELECT review_status FROM place WHERE place_id = %s",
                                 (duplicate,)).fetchone()["review_status"]
    assert review_status == "pending"
    assert pending_places(conn, [duplicate]) == []
    assert counts(conn)["pending_places"] == before["pending_places"] - 1


# --- review_submission -------------------------------------------------------------

def test_approving_a_submission_stamps_it_and_writes_one_log_row(conn, world):
    submission_id = make_submission(conn, world["contributor"], [world["approved_place"]])

    row = decide_submission(conn, submission_id, "approved", world["curator"])

    assert list(row) == ["submission_id", "status", "reviewed_at"]
    assert row["submission_id"] == submission_id
    assert row["status"] == "approved"
    assert row["reviewed_at"] is not None
    entries = log_entries(conn, "submission", submission_id)
    assert len(entries) == 1
    assert entries[0]["action"] == "submission_approved"
    assert entries[0]["actor_id"] == world["curator"]
    assert pending_submissions(conn, [submission_id]) == []


def test_rejecting_stores_the_note_and_it_reaches_the_log(conn, world):
    submission_id = make_submission(conn, world["contributor"])

    row = decide_submission(conn, submission_id, "rejected", world["curator"],
                            note="  Please name the newspaper and the date.  ")

    assert row["status"] == "rejected"
    stored = db.fetch_one("submissions/get_submission", conn=conn, submission_id=submission_id,
                           viewer_id=world["curator"])
    assert stored["review_note"] == "Please name the newspaper and the date."
    assert stored["reviewed_by"] == world["curator"]
    entries = log_entries(conn, "submission", submission_id)
    assert [(e["action"], e["note"]) for e in entries] == [
        ("submission_rejected", "Please name the newspaper and the date.")]


def test_a_blank_note_is_stored_as_no_note(conn, world):
    submission_id = make_submission(conn, world["contributor"])

    decide_submission(conn, submission_id, "approved", world["curator"], note="   ")

    stored = db.fetch_one("submissions/get_submission", conn=conn, submission_id=submission_id,
                           viewer_id=world["curator"])
    assert stored["review_note"] is None
    assert log_entries(conn, "submission", submission_id)[0]["note"] is None


def test_an_admin_can_review_a_submission(conn, world):
    admin = make_user(conn, "admin")
    submission_id = make_submission(conn, world["contributor"])

    assert decide_submission(conn, submission_id, "approved", admin)["status"] == "approved"


@pytest.mark.parametrize("role, is_active", [("contributor", True), ("curator", False)])
def test_only_an_active_curator_or_admin_can_review_a_submission(conn, world, role, is_active):
    reviewer = make_user(conn, role, is_active=is_active)
    submission_id = make_submission(conn, world["contributor"])

    with rejected(conn, pg.InsufficientPrivilege):
        decide_submission(conn, submission_id, "approved", reviewer)

    assert pending_submissions(conn, [submission_id])[0]["submission_id"] == submission_id
    assert log_entries(conn, "submission", submission_id) == []


@pytest.mark.parametrize("second_decision", ["rejected", "approved"])
def test_a_decided_submission_cannot_be_decided_again(conn, world, second_decision):
    other_curator = make_user(conn, "curator")
    submission_id = make_submission(conn, world["contributor"])
    decide_submission(conn, submission_id, "approved", world["curator"], note="Fine.")

    with rejected(conn, pg.CheckViolation):
        decide_submission(conn, submission_id, second_decision, other_curator, note="Changed.")

    stored = db.fetch_one("submissions/get_submission", conn=conn, submission_id=submission_id,
                           viewer_id=world["curator"])
    assert (stored["status"], stored["reviewed_by"], stored["review_note"]) == (
        "approved", world["curator"], "Fine.")
    assert len(log_entries(conn, "submission", submission_id)) == 1


def test_repeating_the_same_decision_is_refused_and_logs_nothing(conn, world):
    submission_id = make_submission(conn, world["contributor"])
    decide_submission(conn, submission_id, "approved", world["curator"], note="Fine.")

    with rejected(conn, pg.CheckViolation):
        decide_submission(conn, submission_id, "approved", world["curator"], note="Fine.")

    assert len(log_entries(conn, "submission", submission_id)) == 1


@pytest.mark.parametrize("decision", ["maybe", "pending"])
def test_an_invalid_submission_decision_is_refused(conn, world, decision):
    submission_id = make_submission(conn, world["contributor"])

    with rejected(conn, pg.CheckViolation):
        decide_submission(conn, submission_id, decision, world["curator"])

    assert log_entries(conn, "submission", submission_id) == []


def test_reviewing_an_unknown_submission_returns_nothing(conn, world):
    assert decide_submission(conn, -1, "approved", world["curator"]) is None


# --- review_place ------------------------------------------------------------------

def test_approving_a_place_stamps_it_and_writes_one_log_row(conn, world):
    place_id = make_place(conn, unique("Gençlik Parkı Gazinosu"), world["neighbourhood"],
                          world["place_type"])

    row = decide_place(conn, place_id, "approved", world["curator"])

    assert list(row) == ["place_id", "review_status", "reviewed_at"]
    assert row["place_id"] == place_id
    assert row["review_status"] == "approved"
    assert row["reviewed_at"] is not None
    entries = log_entries(conn, "place", place_id)
    assert [(e["action"], e["actor_id"]) for e in entries] == [("place_approved", world["curator"])]
    assert pending_places(conn, [place_id]) == []


def test_rejecting_a_place_writes_one_log_row(conn, world):
    place_id = make_bare_place(conn)

    assert decide_place(conn, place_id, "rejected", world["curator"])["review_status"] == "rejected"

    assert [e["action"] for e in log_entries(conn, "place", place_id)] == ["place_rejected"]


def test_a_contributor_cannot_review_a_place(conn, world):
    place_id = make_bare_place(conn, created_by=world["contributor"])

    with rejected(conn, pg.InsufficientPrivilege):
        decide_place(conn, place_id, "approved", world["contributor"])

    assert [r["place_id"] for r in pending_places(conn, [place_id])] == [place_id]
    assert log_entries(conn, "place", place_id) == []


@pytest.mark.parametrize("second_decision", ["approved", "rejected"])
def test_a_decided_place_cannot_be_decided_again(conn, world, second_decision):
    other_curator = make_user(conn, "curator")
    place_id = make_bare_place(conn)
    decide_place(conn, place_id, "rejected", world["curator"])

    with rejected(conn, pg.CheckViolation):
        decide_place(conn, place_id, second_decision, other_curator)

    assert len(log_entries(conn, "place", place_id)) == 1


@pytest.mark.parametrize("decision", ["maybe", "pending"])
def test_an_invalid_place_decision_is_refused(conn, world, decision):
    place_id = make_bare_place(conn)

    with rejected(conn, pg.CheckViolation):
        decide_place(conn, place_id, decision, world["curator"])

    assert log_entries(conn, "place", place_id) == []


def test_a_merged_place_cannot_be_reviewed(conn, world):
    duplicate = make_place(conn, unique("Ulus Sinemasi"), world["neighbourhood"],
                           world["place_type"], exact=("1950-01-01", "1985-01-01"))
    merge_places(conn, duplicate, world["approved_place"], world["curator"])

    assert decide_place(conn, duplicate, "approved", world["curator"]) is None
    assert log_entries(conn, "place", duplicate, action="place_approved") == []


# --- list_recent_decisions ---------------------------------------------------------

def test_recent_decisions_are_newest_first_with_titles_and_notes(conn, world):
    curator_name = username(conn, world["curator"])
    submission_id = make_submission(conn, world["contributor"], title="Last screening")
    place_id = make_place(conn, "Cebeci Sineması", world["neighbourhood"], world["place_type"])
    refused_id = make_submission(conn, world["contributor"], title="Unreadable scan")
    decide_submission(conn, submission_id, "approved", world["curator"])
    decide_place(conn, place_id, "approved", world["curator"])
    decide_submission(conn, refused_id, "rejected", world["curator"], note="Too blurred.")

    rows = db.fetch_all("moderation/list_recent_decisions", conn=conn, limit=500)
    mine = [r for r in rows if (r["target_kind"], r["target_id"]) in
            {("submission", submission_id), ("place", place_id), ("submission", refused_id)}]

    assert list(rows[0]) == ["log_id", "logged_at", "action", "target_kind", "target_id",
                             "target_title", "actor_username", "note"]
    assert [(r["action"], r["target_title"], r["note"]) for r in mine] == [
        ("submission_rejected", "Unreadable scan", "Too blurred."),
        ("place_approved", "Cebeci Sineması", None),
        ("submission_approved", "Last screening", None),
    ]
    assert {r["actor_username"] for r in mine} == {curator_name}
    order = [(r["logged_at"], r["log_id"]) for r in rows]
    assert order == sorted(order, reverse=True)


def test_recent_decisions_leave_out_other_log_entries(conn, world):
    duplicate = make_place(conn, unique("Ulus Sinemasi"), world["neighbourhood"],
                           world["place_type"], exact=("1950-01-01", "1985-01-01"))
    merge_places(conn, duplicate, world["approved_place"], world["curator"])

    rows = db.fetch_all("moderation/list_recent_decisions", conn=conn, limit=500)

    assert {r["action"] for r in rows} <= {"submission_approved", "submission_rejected",
                                           "place_approved", "place_rejected"}
    assert all(r["target_id"] != duplicate for r in rows if r["target_kind"] == "place")


def test_recent_decisions_respect_the_limit(conn, world):
    for _ in range(3):
        decide_submission(conn, make_submission(conn, world["contributor"]), "approved",
                          world["curator"])

    assert len(db.fetch_all("moderation/list_recent_decisions", conn=conn, limit=2)) == 2


# --- queue_counts ------------------------------------------------------------------

def test_queue_counts_follow_the_pending_items(conn, world):
    before = counts(conn)
    assert list(before) == ["pending_submissions", "pending_places"]

    submission_id = make_submission(conn, world["contributor"])
    make_submission(conn, world["contributor"])
    place_id = make_bare_place(conn)
    after_adding = counts(conn)
    assert after_adding["pending_submissions"] == before["pending_submissions"] + 2
    assert after_adding["pending_places"] == before["pending_places"] + 1

    decide_submission(conn, submission_id, "rejected", world["curator"])
    decide_place(conn, place_id, "approved", world["curator"])
    after_deciding = counts(conn)
    assert after_deciding["pending_submissions"] == before["pending_submissions"] + 1
    assert after_deciding["pending_places"] == before["pending_places"]
