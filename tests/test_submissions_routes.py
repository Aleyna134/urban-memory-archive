"""The submission form, "my submissions" and the submission pages through the Flask routes."""
from __future__ import annotations

import io

import pytest
from helpers import (
    make_neighbourhood,
    make_place,
    make_place_type,
    make_submission,
    make_user,
    merge_places,
    review_place,
    review_submission,
    unique,
)

LIFETIME = ("1970-01-01", "1990-01-01")


@pytest.fixture
def uploads(client, tmp_path):
    client.application.config["UPLOAD_FOLDER"] = str(tmp_path)
    return tmp_path


def a_place(conn, reviewer_id=None, created_by=None, name=None) -> int:
    return make_place(conn, name or unique("Place"), make_neighbourhood(conn),
                      make_place_type(conn), exact=LIFETIME, reviewer_id=reviewer_id,
                      created_by=created_by)


def form(place_ids, **overrides) -> dict:
    data = {"kind": "memory", "title": unique("Memory"), "body": "We met there every Sunday.",
            "place_id": [str(place_id) for place_id in place_ids]}
    return data | overrides


def count(conn, table) -> int:
    return conn.execute(f"SELECT count(*) AS n FROM {table}").fetchone()["n"]


def test_anonymous_visitors_are_redirected_to_log_in(client):
    for path in ("/submissions/new", "/submissions/mine"):
        response = client.get(path)
        assert response.status_code == 302
        assert "/login" in response.headers["Location"]


def test_a_submission_with_two_places_is_stored_pending_and_listed(client, conn, login, uploads):
    user_id = make_user(conn)
    login(user_id)
    places = [a_place(conn), a_place(conn)]
    data = form(places)
    response = client.post("/submissions/new", data=data)
    assert response.status_code == 302
    assert response.headers["Location"].endswith("/submissions/mine")
    row = conn.execute("SELECT submission_id, status FROM submission WHERE submitted_by = %s",
                       (user_id,)).fetchone()
    assert row["status"] == "pending"
    links = conn.execute("SELECT place_id FROM submission_place WHERE submission_id = %s",
                         (row["submission_id"],)).fetchall()
    assert {link["place_id"] for link in links} == set(places)
    page = client.get("/submissions/mine").get_data(as_text=True)
    assert data["title"] in page
    assert "badge-pending" in page


def test_the_form_can_start_with_a_chosen_place(client, conn, login):
    login(make_user(conn))
    place_id = a_place(conn, make_user(conn, "curator"))
    page = client.get("/submissions/new", query_string={"place_id": place_id}).get_data(as_text=True)
    assert f'name="place_id" value="{place_id}"' in page


def test_the_form_offers_only_places_the_user_may_see(client, conn, login):
    user_id, curator_id = make_user(conn), make_user(conn, "curator")
    login(user_id)
    own = a_place(conn, created_by=user_id)
    others = a_place(conn, created_by=make_user(conn))
    refused = a_place(conn, created_by=user_id)
    review_place(conn, refused, curator_id, decision="rejected")

    page = client.get("/submissions/new",
                      query_string={"place_id": [own, others, refused]}).get_data(as_text=True)

    assert f'name="place_id" value="{own}"' in page
    assert f'name="place_id" value="{others}"' not in page
    assert f'name="place_id" value="{refused}"' not in page


def test_no_text_and_no_file_shows_the_database_message_and_stores_nothing(client, conn, login, uploads):
    user_id = make_user(conn)
    login(user_id)
    place_id = a_place(conn, created_by=user_id)
    before = count(conn, "submission")
    data = form([place_id], body="", title="Kept title")
    response = client.post("/submissions/new", data=data)
    page = response.get_data(as_text=True)
    assert response.status_code == 200
    assert "A submission needs a text, an uploaded file, or both." in page
    assert "Kept title" in page
    assert f'name="place_id" value="{place_id}"' in page
    assert count(conn, "submission") == before


def test_a_submission_without_places_is_refused(client, conn, login, uploads):
    login(make_user(conn))
    before = count(conn, "submission")
    response = client.post("/submissions/new", data=form([]))
    assert "Choose at least one place" in response.get_data(as_text=True)
    assert count(conn, "submission") == before


def test_linking_to_a_merged_place_leaves_no_submission_behind(client, conn, login, uploads):
    login(make_user(conn))
    curator_id = make_user(conn, "curator")
    source, target = a_place(conn, curator_id), a_place(conn, curator_id)
    merge_places(conn, source, target, curator_id)
    before = (count(conn, "submission"), count(conn, "submission_place"))
    response = client.post("/submissions/new", data=form([target, source]))
    assert response.status_code == 200
    assert "merged" in response.get_data(as_text=True)
    assert (count(conn, "submission"), count(conn, "submission_place")) == before


def test_a_failed_submission_deletes_its_uploaded_file(client, conn, login, uploads):
    login(make_user(conn))
    data = form([a_place(conn)], body="", file=(io.BytesIO(b"x"), "scan.txt"))
    data["source_date_earliest"] = "1980-01-01"
    data["source_date_latest"] = "1970-01-01"
    response = client.post("/submissions/new", data=data, content_type="multipart/form-data")
    assert "earliest source date is after the latest" in response.get_data(as_text=True)
    assert list(uploads.iterdir()) == []


def test_a_file_type_that_is_not_accepted_is_refused(client, conn, login, uploads):
    login(make_user(conn))
    before = count(conn, "submission")
    data = form([a_place(conn)], file=(io.BytesIO(b"MZ"), "program.exe"))
    response = client.post("/submissions/new", data=data, content_type="multipart/form-data")
    assert "That file type is not accepted" in response.get_data(as_text=True)
    assert count(conn, "submission") == before
    assert list(uploads.iterdir()) == []


def test_an_upload_is_served_to_its_owner_but_not_to_others_while_pending(client, conn, login, uploads):
    owner_id = make_user(conn)
    login(owner_id)
    content = b"\x89PNG not really"
    data = form([a_place(conn)], body="", file=(io.BytesIO(content), "Old Photo.PNG"))
    assert client.post("/submissions/new", data=data,
                       content_type="multipart/form-data").status_code == 302
    row = conn.execute("SELECT submission_id, file_path FROM submission WHERE submitted_by = %s",
                       (owner_id,)).fetchone()
    assert row["file_path"].endswith(".png")
    assert (uploads / row["file_path"]).read_bytes() == content
    file_url = f"/submissions/{row['submission_id']}/file"

    detail = client.get(f"/submissions/{row['submission_id']}").get_data(as_text=True)
    assert f'<img class="submission-image" src="{file_url}"' in detail
    served = client.get(file_url)
    assert served.status_code == 200
    assert served.data == content
    served.close()

    login(make_user(conn))
    assert client.get(file_url).status_code == 404
    assert client.get(f"/submissions/{row['submission_id']}").status_code == 404

    login(make_user(conn, "curator"))
    assert client.get(f"/submissions/{row['submission_id']}").status_code == 200


def test_an_approved_submission_page_is_public(client, conn):
    author_id, curator_id = make_user(conn), make_user(conn, "curator")
    place_id = a_place(conn, curator_id)
    submission_id = make_submission(conn, author_id, [place_id], title="Public memory")
    assert client.get(f"/submissions/{submission_id}").status_code == 404
    review_submission(conn, submission_id, curator_id, note="Checked against the archive.")
    response = client.get(f"/submissions/{submission_id}")
    page = response.get_data(as_text=True)
    assert response.status_code == 200
    assert "Public memory" in page
    assert "Checked against the archive." in page
    assert f'href="/places/{place_id}"' in page


def test_an_approved_submission_lists_a_pending_place_only_to_its_creator_and_curators(
        client, conn, login):
    author_id, curator_id, creator_id = make_user(conn), make_user(conn, "curator"), make_user(conn)
    approved = a_place(conn, curator_id, name=unique("Approved place"))
    pending_name = unique("Pending place")
    pending = a_place(conn, created_by=creator_id, name=pending_name)
    submission_id = make_submission(conn, author_id, [approved, pending], reviewer_id=curator_id)
    url = f"/submissions/{submission_id}"

    public = client.get(url).get_data(as_text=True)
    assert f'href="/places/{approved}"' in public
    assert f'href="/places/{pending}"' not in public and pending_name not in public

    login(author_id)
    assert f'href="/places/{pending}"' not in client.get(url).get_data(as_text=True)

    for viewer in (creator_id, curator_id):
        login(viewer)
        page = client.get(url).get_data(as_text=True)
        assert f'href="/places/{approved}"' in page and f'href="/places/{pending}"' in page


def test_my_submissions_shows_the_review_outcome(client, conn, login):
    author_id, curator_id = make_user(conn), make_user(conn, "curator")
    submission_id = make_submission(conn, author_id, [a_place(conn, curator_id)])
    review_submission(conn, submission_id, curator_id, decision="rejected", note="No source given.")
    login(author_id)
    page = client.get("/submissions/mine").get_data(as_text=True)
    assert "badge-rejected" in page
    assert "No source given." in page
