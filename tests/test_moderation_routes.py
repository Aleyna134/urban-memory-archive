"""The moderation queue and its approve / reject forms through the Flask routes."""
from __future__ import annotations

from helpers import (
    log_entries,
    make_neighbourhood,
    make_place,
    make_place_type,
    make_submission,
    make_user,
    merge_places,
    review_place,
    unique,
)

LIFETIME = ("1970-01-01", "1990-01-01")


def pending_place(conn, name=None, created_by=None) -> int:
    return make_place(conn, name or unique("Place"), make_neighbourhood(conn), make_place_type(conn),
                      exact=LIFETIME, created_by=created_by)


def status_of(conn, submission_id) -> dict:
    return conn.execute(
        "SELECT status, review_note, reviewed_by FROM submission WHERE submission_id = %s",
        (submission_id,),
    ).fetchone()


def review_status_of(conn, place_id) -> str:
    return conn.execute(
        "SELECT review_status FROM place WHERE place_id = %s", (place_id,)
    ).fetchone()["review_status"]


def decide_submission(client, submission_id, decision, note="", **extra):
    return client.post(f"/moderation/submissions/{submission_id}",
                       data={"decision": decision, "note": note} | extra, follow_redirects=True)


def test_anonymous_visitors_are_redirected_and_contributors_refused(client, conn, login):
    response = client.get("/moderation")
    assert response.status_code == 302
    assert "/login" in response.headers["Location"]

    login(make_user(conn, "contributor"))
    assert client.get("/moderation").status_code == 403
    assert client.post("/moderation/submissions/1", data={"decision": "approved"}).status_code == 403
    assert client.post("/moderation/places/1", data={"decision": "approved"}).status_code == 403


def test_queue_lists_pending_items_for_curators_and_admins(client, conn, login):
    submitter = make_user(conn)
    place_id = pending_place(conn, "Queue Hotel", created_by=submitter)
    title = unique("Queue memory")
    make_submission(conn, submitter, [place_id], title=title)

    for role in ("curator", "admin"):
        login(make_user(conn, role))
        response = client.get("/moderation")
        assert response.status_code == 200
        page = response.get_data(as_text=True)
        assert title in page
        assert "Queue Hotel" in page
        assert "Pending submissions" in page and "Pending places" in page
        assert "Recent decisions" in page


def test_a_pending_place_linked_to_a_submission_is_badged(client, conn, login):
    place_id = pending_place(conn, "Badge Cinema")
    make_submission(conn, make_user(conn), [place_id], title=unique("Linked"))
    login(make_user(conn, "curator"))
    page = client.get("/moderation").get_data(as_text=True)
    assert f'href="/places/{place_id}">Badge Cinema</a>' in page
    assert "badge-pending" in page


def test_a_rejected_place_linked_to_a_submission_is_badged(client, conn, login):
    curator_id = make_user(conn, "curator")
    place_id = pending_place(conn, "Refused Cinema")
    make_submission(conn, make_user(conn), [place_id], title=unique("Linked"))
    review_place(conn, place_id, curator_id, decision="rejected")
    login(curator_id)
    page = client.get("/moderation").get_data(as_text=True)
    assert f'href="/places/{place_id}">Refused Cinema</a>' in page
    assert '<span class="badge badge-rejected">rejected</span>' in page


def test_the_kind_filter_narrows_the_submissions(client, conn, login):
    submitter = make_user(conn)
    memory = make_submission(conn, submitter, title=unique("Only memory"), kind="memory")
    photo = make_submission(conn, submitter, title=unique("Only photo"), kind="photo")
    login(make_user(conn, "curator"))

    page = client.get("/moderation?kind=photo").get_data(as_text=True)
    assert f"/submissions/{photo}" in page
    assert f'href="/submissions/{memory}"' not in page

    page = client.get("/moderation?kind=not-a-kind").get_data(as_text=True)
    assert f'href="/submissions/{memory}"' in page and f'href="/submissions/{photo}"' in page


def test_approving_a_submission_stores_the_note_and_logs_once(client, conn, login):
    curator = make_user(conn, "curator")
    submission_id = make_submission(conn, make_user(conn), title=unique("To approve"))
    login(curator)

    response = decide_submission(client, submission_id, "approved", note="  Checked against the archive  ")
    assert "was approved" in response.get_data(as_text=True)

    row = status_of(conn, submission_id)
    assert row["status"] == "approved"
    assert row["review_note"] == "Checked against the archive"
    assert row["reviewed_by"] == curator
    entries = log_entries(conn, "submission", submission_id)
    assert [entry["action"] for entry in entries] == ["submission_approved"]
    assert entries[0]["note"] == "Checked against the archive"


def test_the_kind_filter_survives_a_decision(client, conn, login):
    submission_id = make_submission(conn, make_user(conn), kind="photo")
    login(make_user(conn, "curator"))
    response = client.post(f"/moderation/submissions/{submission_id}",
                           data={"decision": "rejected", "kind": "photo"})
    assert response.status_code == 302
    assert response.headers["Location"].endswith("/moderation?kind=photo")


def test_rejecting_a_place_logs_once_and_removes_it_from_the_queue(client, conn, login):
    curator = make_user(conn, "curator")
    place_id = pending_place(conn, "Rejected Garage")
    login(curator)

    response = client.post(f"/moderation/places/{place_id}", data={"decision": "rejected"},
                           follow_redirects=True)
    page = response.get_data(as_text=True)
    assert "was rejected" in page
    assert review_status_of(conn, place_id) == "rejected"
    assert [entry["action"] for entry in log_entries(conn, "place", place_id)] == ["place_rejected"]
    assert "Rejected Garage" not in page.split("Recent decisions")[0]


def test_deciding_an_item_twice_shows_the_database_message_and_logs_nothing_more(client, conn, login):
    login(make_user(conn, "curator"))
    submission_id = make_submission(conn, make_user(conn))
    decide_submission(client, submission_id, "approved")

    response = decide_submission(client, submission_id, "rejected")
    page = response.get_data(as_text=True)
    assert "already reviewed" in page
    assert status_of(conn, submission_id)["status"] == "approved"
    assert len(log_entries(conn, "submission", submission_id)) == 1

    place_id = pending_place(conn)
    client.post(f"/moderation/places/{place_id}", data={"decision": "approved"})
    client.post(f"/moderation/places/{place_id}", data={"decision": "rejected"})
    assert review_status_of(conn, place_id) == "approved"
    assert len(log_entries(conn, "place", place_id)) == 1


def test_an_invalid_decision_is_refused_by_the_database(client, conn, login):
    login(make_user(conn, "curator"))
    submission_id = make_submission(conn, make_user(conn))
    decide_submission(client, submission_id, "maybe")
    assert status_of(conn, submission_id)["status"] == "pending"
    assert log_entries(conn, "submission", submission_id) == []


def test_an_unknown_item_is_reported(client, conn, login):
    login(make_user(conn, "curator"))
    response = decide_submission(client, 2_000_000_000, "approved")
    assert "does not exist" in response.get_data(as_text=True)
    response = client.post("/moderation/places/2000000000", data={"decision": "approved"},
                           follow_redirects=True)
    assert "does not exist" in response.get_data(as_text=True)


def test_a_merged_pending_place_is_not_shown_and_cannot_be_reviewed(client, conn, login):
    admin = make_user(conn, "admin")
    source = pending_place(conn, "Merged Away Bakery")
    target = pending_place(conn, "Merge Target Bakery")
    merge_places(conn, source, target, admin)
    login(admin)

    page = client.get("/moderation").get_data(as_text=True)
    assert "Merge Target Bakery" in page
    assert "Merged Away Bakery" not in page

    response = client.post(f"/moderation/places/{source}", data={"decision": "approved"},
                           follow_redirects=True)
    assert "merged" in response.get_data(as_text=True)
    assert log_entries(conn, "place", source, "place_approved") == []
