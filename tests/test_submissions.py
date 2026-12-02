"""Query tests for memories and sources and their place links (app/sql/submissions/).

Every test builds the users, places and submissions it needs; the test
transaction is rolled back afterwards.
"""
from __future__ import annotations

import datetime as dt

import psycopg.errors as pg
import pytest

from app import db
from tests.helpers import (add_name, make_neighbourhood, make_place, make_place_type,
                           make_submission, make_user, merge_places, rejected, review_place,
                           review_submission, unique)


@pytest.fixture
def world(conn):
    """A contributor, a curator and two approved places in one neighbourhood."""
    curator = make_user(conn, "curator")
    neighbourhood = make_neighbourhood(conn, name=unique("Kızılay"), district="Çankaya")
    place_type = make_place_type(conn)
    return {
        "contributor": make_user(conn),
        "curator": curator,
        "neighbourhood": neighbourhood,
        "place_type": place_type,
        "place_a": make_place(conn, unique("Büyük Sinema"), neighbourhood, place_type,
                              reviewer_id=curator, exact=("1950-01-01", "1990-01-01")),
        "place_b": make_place(conn, unique("Ankara Palas Pastanesi"), neighbourhood, place_type,
                              reviewer_id=curator, exact=("1960-01-01", "2001-01-01")),
    }


def insert_submission(conn, submitted_by, kind="memory", title=None, body="I remember it.",
                      file_path=None, source_date_earliest=None, source_date_latest=None) -> int:
    row = db.fetch_one("submissions/insert_submission", conn=conn,
                       submitted_by=submitted_by, kind=kind, title=title or unique("Memory"),
                       body=body, file_path=file_path,
                       source_date_earliest=source_date_earliest,
                       source_date_latest=source_date_latest)
    return row["submission_id"]


def link_place(conn, submission_id, place_id) -> int:
    return db.execute("submissions/link_place", conn=conn,
                      submission_id=submission_id, place_id=place_id)


def stored(conn, submission_id, viewer_id=None) -> dict | None:
    return db.fetch_one("submissions/get_submission", conn=conn, submission_id=submission_id,
                        viewer_id=viewer_id)


def places_by_ids(conn, place_ids, viewer_id) -> list[dict]:
    return db.fetch_all("submissions/list_places_by_ids", conn=conn, place_ids=place_ids,
                        viewer_id=viewer_id)


# --- insert_submission ------------------------------------------------------------

def test_insert_submission_creates_a_pending_submission(conn, world):
    submission_id = insert_submission(conn, world["contributor"], kind="oral_account",
                                      title="Matinee on Sunday", body="We queued for hours.",
                                      source_date_earliest="1975-01-01",
                                      source_date_latest="1979-12-31")

    row = stored(conn, submission_id)
    assert row["status"] == "pending"
    assert row["reviewed_by"] is None and row["reviewed_at"] is None
    assert row["kind"] == "oral_account"
    assert row["body"] == "We queued for hours."
    assert row["source_date_earliest"] == dt.date(1975, 1, 1)
    assert row["source_date_latest"] == dt.date(1979, 12, 31)


def test_empty_date_fields_are_stored_as_unknown(conn, world):
    submission_id = insert_submission(conn, world["contributor"],
                                      source_date_earliest="", source_date_latest=None)

    row = stored(conn, submission_id)
    assert row["source_date_earliest"] is None
    assert row["source_date_latest"] is None


def test_file_without_text_is_accepted(conn, world):
    submission_id = insert_submission(conn, world["contributor"], kind="photo", body=None,
                                      file_path="uploads/photo.jpg")

    row = stored(conn, submission_id)
    assert row["body"] is None
    assert row["file_path"] == "uploads/photo.jpg"


def test_no_text_and_no_file_is_refused(conn, world):
    with rejected(conn, pg.CheckViolation):
        insert_submission(conn, world["contributor"], body=None, file_path=None)


def test_blank_text_and_no_file_is_refused(conn, world):
    with rejected(conn, pg.CheckViolation):
        insert_submission(conn, world["contributor"], body="   ", file_path=None)


def test_invalid_kind_is_refused(conn, world):
    with rejected(conn, pg.CheckViolation):
        insert_submission(conn, world["contributor"], kind="rumour")


def test_source_date_earliest_after_latest_is_refused(conn, world):
    with rejected(conn, pg.CheckViolation):
        insert_submission(conn, world["contributor"],
                          source_date_earliest="1990-01-01", source_date_latest="1980-01-01")


# --- link_place -------------------------------------------------------------------

def test_link_place_links_each_chosen_place(conn, world):
    submission_id = insert_submission(conn, world["contributor"])

    assert link_place(conn, submission_id, world["place_a"]) == 1
    assert link_place(conn, submission_id, world["place_b"]) == 1

    linked = {p["place_id"] for p in stored(conn, submission_id)["places"]}
    assert linked == {world["place_a"], world["place_b"]}


def test_same_place_linked_twice_is_refused(conn, world):
    submission_id = insert_submission(conn, world["contributor"])
    link_place(conn, submission_id, world["place_a"])

    with rejected(conn, pg.UniqueViolation):
        link_place(conn, submission_id, world["place_a"])


def test_linking_to_a_merged_place_is_refused(conn, world):
    merge_places(conn, world["place_b"], world["place_a"], world["curator"])
    submission_id = insert_submission(conn, world["contributor"])

    with rejected(conn, pg.CheckViolation):
        link_place(conn, submission_id, world["place_b"])


def test_no_links_are_left_behind_when_the_insert_fails_midway(conn, world):
    merge_places(conn, world["place_b"], world["place_a"], world["curator"])
    title = unique("Half-linked memory")
    created = {}

    # The same shape as the route: one transaction for the submission and all
    # its links. The first link succeeds, the second (to the merged place) fails.
    with rejected(conn, pg.CheckViolation):
        with conn.transaction():
            created["id"] = insert_submission(conn, world["contributor"], title=title)
            link_place(conn, created["id"], world["place_a"])
            link_place(conn, created["id"], world["place_b"])

    assert stored(conn, created["id"]) is None
    assert db.fetch_all("submissions/list_my_submissions", conn=conn,
                        user_id=world["contributor"]) == []
    links = conn.execute("SELECT count(*) AS n FROM submission_place WHERE submission_id = %s",
                         (created["id"],)).fetchone()
    assert links["n"] == 0


# --- list_my_submissions ----------------------------------------------------------

def test_list_my_submissions_shows_only_the_users_own_newest_first(conn, world):
    other = make_user(conn)
    first = make_submission(conn, world["contributor"], [world["place_a"]])
    make_submission(conn, other, [world["place_a"]])
    second = make_submission(conn, world["contributor"], [world["place_b"]])

    rows = db.fetch_all("submissions/list_my_submissions", conn=conn,
                        user_id=world["contributor"])

    assert [r["submission_id"] for r in rows] == [second, first]
    assert list(rows[0]) == ["submission_id", "kind", "title", "status", "submitted_at",
                             "reviewed_at", "review_note", "reviewer_username", "file_path",
                             "places"]


def test_list_my_submissions_shows_status_and_review_note_after_a_decision(conn, world):
    curator_name = db.fetch_one("users/get_user_by_id", conn=conn,
                                user_id=world["curator"])["username"]
    approved = make_submission(conn, world["contributor"], [world["place_a"]])
    refused = make_submission(conn, world["contributor"], [world["place_b"]])
    waiting = make_submission(conn, world["contributor"], [world["place_a"]])
    review_submission(conn, approved, world["curator"], "approved", "Thank you.")
    review_submission(conn, refused, world["curator"], "rejected", "Please name your source.")

    rows = {r["submission_id"]: r for r in db.fetch_all(
        "submissions/list_my_submissions", conn=conn, user_id=world["contributor"])}

    assert rows[approved]["status"] == "approved"
    assert rows[approved]["review_note"] == "Thank you."
    assert rows[approved]["reviewer_username"] == curator_name
    assert rows[approved]["reviewed_at"] is not None
    assert rows[refused]["status"] == "rejected"
    assert rows[refused]["review_note"] == "Please name your source."
    assert rows[waiting]["status"] == "pending"
    assert rows[waiting]["reviewer_username"] is None
    assert rows[waiting]["reviewed_at"] is None


def test_list_my_submissions_names_places_by_their_current_name(conn, world):
    place = make_place(conn, "Yeni Sinema", world["neighbourhood"], world["place_type"],
                       exact=("1970-01-01", None))
    add_name(conn, place, "Eski Sinema", exact=("1950-01-01", "1970-01-01"))
    with_place = make_submission(conn, world["contributor"], [place])
    without_place = make_submission(conn, world["contributor"])

    rows = {r["submission_id"]: r for r in db.fetch_all(
        "submissions/list_my_submissions", conn=conn, user_id=world["contributor"])}

    assert rows[with_place]["places"] == [
        {"place_id": place, "name": "Yeni Sinema", "review_status": "pending"}]
    assert rows[without_place]["places"] == []


def test_links_follow_a_merge_to_the_target_place(conn, world):
    submission_id = make_submission(conn, world["contributor"], [world["place_b"]])
    merge_places(conn, world["place_b"], world["place_a"], world["curator"])

    row = db.fetch_one("submissions/list_my_submissions", conn=conn,
                       user_id=world["contributor"])

    assert row["submission_id"] == submission_id
    assert [p["place_id"] for p in row["places"]] == [world["place_a"]]


# --- get_submission ---------------------------------------------------------------

def test_get_submission_returns_the_full_submission(conn, world):
    submission_id = insert_submission(conn, world["contributor"], kind="document",
                                      title="Programme leaflet", body="Season programme.",
                                      file_path="uploads/leaflet.pdf",
                                      source_date_latest="1968-12-31")
    link_place(conn, submission_id, world["place_a"])
    review_submission(conn, submission_id, world["curator"], "rejected", "Unreadable scan.")
    names = {u: db.fetch_one("users/get_user_by_id", conn=conn, user_id=u)["username"]
             for u in (world["contributor"], world["curator"])}

    row = stored(conn, submission_id)

    assert list(row) == ["submission_id", "submitted_by", "submitter_username", "kind", "title",
                         "body", "file_path", "source_date_earliest", "source_date_latest",
                         "status", "submitted_at", "reviewed_by", "reviewer_username",
                         "reviewed_at", "review_note", "places"]
    assert row["submitter_username"] == names[world["contributor"]]
    assert row["reviewer_username"] == names[world["curator"]]
    assert row["status"] == "rejected"
    assert row["review_note"] == "Unreadable scan."
    assert row["source_date_earliest"] is None
    assert row["source_date_latest"] == dt.date(1968, 12, 31)
    assert [p["place_id"] for p in row["places"]] == [world["place_a"]]


def test_get_submission_of_unknown_id_returns_nothing(conn):
    assert stored(conn, -1) is None


def test_get_submission_lists_a_pending_place_only_to_its_creator_and_curators(conn, world):
    creator = make_user(conn)
    other = make_user(conn)
    pending = make_place(conn, unique("Pending place"), world["neighbourhood"],
                         world["place_type"], created_by=creator)
    submission_id = make_submission(conn, world["contributor"],
                                    place_ids=[world["place_a"], pending],
                                    reviewer_id=world["curator"])

    def linked(viewer_id):
        return {p["place_id"] for p in stored(conn, submission_id, viewer_id)["places"]}

    assert stored(conn, submission_id)["status"] == "approved"
    assert linked(None) == {world["place_a"]}
    assert linked(other) == {world["place_a"]}
    assert linked(creator) == {world["place_a"], pending}
    assert linked(world["curator"]) == {world["place_a"], pending}


def test_get_submission_lists_a_rejected_place_only_to_its_creator_and_curators(conn, world):
    creator = make_user(conn)
    rejected_place = make_place(conn, unique("Rejected place"), world["neighbourhood"],
                                world["place_type"], created_by=creator)
    submission_id = make_submission(conn, world["contributor"], place_ids=[rejected_place],
                                    reviewer_id=world["curator"])
    review_place(conn, rejected_place, world["curator"], decision="rejected")

    assert stored(conn, submission_id)["places"] == []
    assert [p["review_status"] for p in stored(conn, submission_id, creator)["places"]]         == ["rejected"]
    assert len(stored(conn, submission_id, world["curator"])["places"]) == 1


def test_get_submission_hides_pending_places_from_an_inactive_curator(conn, world):
    former = make_user(conn, "curator", is_active=False)
    pending = make_place(conn, unique("Pending place"), world["neighbourhood"],
                         world["place_type"])
    submission_id = make_submission(conn, world["contributor"], place_ids=[pending],
                                    reviewer_id=world["curator"])

    assert stored(conn, submission_id, former)["places"] == []


# --- list_places_by_ids -----------------------------------------------------------

def test_list_places_by_ids_returns_active_places_only(conn, world):
    pending = make_place(conn, unique("Pending place"), world["neighbourhood"], world["place_type"])
    merge_places(conn, world["place_b"], world["place_a"], world["curator"])

    rows = places_by_ids(conn, [world["place_a"], world["place_b"], pending, -1],
                         world["curator"])

    by_id = {r["place_id"]: r for r in rows}
    assert set(by_id) == {world["place_a"], pending}
    assert list(rows[0]) == ["place_id", "name", "neighbourhood", "district", "review_status"]
    assert by_id[world["place_a"]]["review_status"] == "approved"
    assert by_id[world["place_a"]]["district"] == "Çankaya"
    assert by_id[pending]["review_status"] == "pending"


def test_list_places_by_ids_shows_a_contributor_their_own_pending_place_only(conn, world):
    own = make_place(conn, unique("Own pending"), world["neighbourhood"], world["place_type"],
                     created_by=world["contributor"])
    others = make_place(conn, unique("Other pending"), world["neighbourhood"],
                        world["place_type"], created_by=make_user(conn))
    ids = [world["place_a"], own, others]

    assert {r["place_id"] for r in places_by_ids(conn, ids, world["contributor"])}         == {world["place_a"], own}
    assert {r["place_id"] for r in places_by_ids(conn, ids, None)} == {world["place_a"]}
    assert {r["place_id"] for r in places_by_ids(conn, ids, world["curator"])} == set(ids)


def test_list_places_by_ids_never_returns_a_rejected_place(conn, world):
    admin = make_user(conn, "admin")
    rejected_place = make_place(conn, unique("Rejected place"), world["neighbourhood"],
                                world["place_type"], created_by=world["contributor"])
    review_place(conn, rejected_place, world["curator"], decision="rejected")

    for viewer in (None, world["contributor"], world["curator"], admin):
        assert places_by_ids(conn, [rejected_place], viewer) == []


def test_list_places_by_ids_with_no_ids_returns_nothing(conn, world):
    assert places_by_ids(conn, [], world["curator"]) == []


# --- list_for_place ---------------------------------------------------------------

def test_list_for_place_shows_only_approved_submissions(conn, world):
    approved = make_submission(conn, world["contributor"], [world["place_a"]],
                               reviewer_id=world["curator"])
    make_submission(conn, world["contributor"], [world["place_a"]])
    make_submission(conn, world["contributor"], [world["place_a"]],
                    reviewer_id=world["curator"], decision="rejected")
    make_submission(conn, world["contributor"], [world["place_b"]],
                    reviewer_id=world["curator"])

    rows = db.fetch_all("submissions/list_for_place", conn=conn, place_id=world["place_a"])

    assert [r["submission_id"] for r in rows] == [approved]
    assert list(rows[0]) == ["submission_id", "kind", "title", "body", "file_path",
                             "source_date_earliest", "source_date_latest",
                             "submitter_username", "submitted_at"]


def test_list_for_place_orders_by_source_date_with_unknown_last(conn, world):
    def approved_with_dates(earliest, latest):
        submission_id = insert_submission(conn, world["contributor"],
                                          source_date_earliest=earliest,
                                          source_date_latest=latest)
        link_place(conn, submission_id, world["place_a"])
        review_submission(conn, submission_id, world["curator"])
        return submission_id

    undated = approved_with_dates(None, None)
    seventies = approved_with_dates("1970-01-01", "1979-12-31")
    before_1960 = approved_with_dates(None, "1960-01-01")
    eighties = approved_with_dates("1980-06-01", None)

    rows = db.fetch_all("submissions/list_for_place", conn=conn, place_id=world["place_a"])

    assert [r["submission_id"] for r in rows] == [before_1960, seventies, eighties, undated]
