"""Pages for collections, the curator screens and the report view administration."""
from __future__ import annotations

from app import db
from tests.helpers import make_neighbourhood, make_place, make_user, unique
from tests.test_collections import (a_place, add_place, cinema_type, collection_places,
                                    get_collection, new_collection, report_view,
                                    set_published, start_published, start_unpublished)


def _curator(conn, login):
    curator = make_user(conn, "curator")
    login(curator)
    return curator


# --- public pages ----------------------------------------------------------------------

def test_list_shows_published_collections_and_hides_unpublished(client, conn):
    curator = make_user(conn, "curator")
    shown = new_collection(conn, curator, title=unique("Shown collection"))
    hidden = new_collection(conn, curator, title=unique("Hidden collection"))
    set_published(conn, shown, True, curator)

    page = client.get("/collections").get_data(as_text=True)

    assert get_collection(conn, shown)["title"] in page
    assert get_collection(conn, hidden)["title"] not in page


def test_list_links_only_published_report_views(client, conn):
    admin = make_user(conn, "admin")
    start_published(conn, "closed_cinemas", admin)
    start_unpublished(conn, "type_trend", admin)

    page = client.get("/collections").get_data(as_text=True)

    assert "/collections/reports/closed_cinemas" in page
    assert "/collections/reports/type_trend" not in page


def test_unpublished_collection_is_404_for_the_public_and_visible_to_curators(client, conn, login):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator, title=unique("Draft"))

    assert client.get(f"/collections/{collection_id}").status_code == 404
    login(curator)
    response = client.get(f"/collections/{collection_id}")
    assert response.status_code == 200
    assert "not published" in response.get_data(as_text=True)


def test_unknown_collection_is_404(client):
    assert client.get("/collections/999999999").status_code == 404


def test_public_page_hides_pending_places_and_curators_see_them_marked(client, conn, login):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)
    approved = unique("Approved place")
    pending = unique("Pending place")
    add_place(conn, collection_id, a_place(conn, name=approved, reviewer_id=curator), curator,
              note="Remembered by neighbours")
    add_place(conn, collection_id, a_place(conn, name=pending), curator)
    set_published(conn, collection_id, True, curator)

    public = client.get(f"/collections/{collection_id}").get_data(as_text=True)
    assert approved in public and "Remembered by neighbours" in public
    assert pending not in public

    login(curator)
    staff = client.get(f"/collections/{collection_id}").get_data(as_text=True)
    assert pending in staff and "badge-pending" in staff


# --- curator screens -------------------------------------------------------------------

def test_contributor_and_anonymous_cannot_manage_or_edit(client, conn, login):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)
    assert client.get("/collections/manage").status_code in (302, 401, 403)
    login(make_user(conn, "contributor"))
    for path in ("/collections/manage", f"/collections/{collection_id}/edit"):
        assert client.get(path).status_code == 403
    assert client.post("/collections/manage", data={"title": "x"}).status_code == 403
    assert client.post(f"/collections/{collection_id}/publish",
                       data={"is_published": "yes"}).status_code == 403


def test_create_collection_redirects_to_its_edit_page(client, conn, login):
    _curator(conn, login)
    title = unique("Lost bookshops")

    response = client.post("/collections/manage", data={"title": title, "description": "Ulus"})

    assert response.status_code == 302
    rows = [r for r in db.fetch_all("collections/list_all", conn=conn) if r["title"] == title]
    assert len(rows) == 1 and rows[0]["is_published"] is False
    assert response.headers["Location"].endswith(f"/collections/{rows[0]['collection_id']}/edit")


def test_create_with_blank_title_shows_the_database_message_and_keeps_input(client, conn, login):
    _curator(conn, login)

    page = client.post("/collections/manage",
                       data={"title": "  ", "description": "Kept text"}).get_data(as_text=True)

    assert "Enter a title for the collection." in page
    assert "Kept text" in page


def test_publish_and_unpublish_buttons(client, conn, login):
    curator = _curator(conn, login)
    collection_id = new_collection(conn, curator)
    url = f"/collections/{collection_id}/publish"

    client.post(url, data={"is_published": "yes"})
    assert get_collection(conn, collection_id)["is_published"] is True

    page = client.post(url, data={"is_published": "yes"}, follow_redirects=True).get_data(as_text=True)
    assert "Nothing was changed" in page

    client.post(url, data={"is_published": "no"})
    assert get_collection(conn, collection_id)["is_published"] is False


def test_manage_page_lists_unpublished_collections_with_counts(client, conn, login):
    curator = _curator(conn, login)
    title = unique("Draft shelf")
    collection_id = new_collection(conn, curator, title=title)
    add_place(conn, collection_id, a_place(conn), curator)

    page = client.get("/collections/manage").get_data(as_text=True)

    assert title in page and "not published" in page


def test_edit_title_and_description(client, conn, login):
    curator = _curator(conn, login)
    collection_id = new_collection(conn, curator)
    new_title = unique("Renamed")

    client.post(f"/collections/{collection_id}/edit",
                data={"title": new_title, "description": "New text"})

    row = get_collection(conn, collection_id)
    assert (row["title"], row["description"]) == (new_title, "New text")


def test_edit_with_blank_title_is_refused_and_input_kept(client, conn, login):
    curator = _curator(conn, login)
    collection_id = new_collection(conn, curator)
    original = get_collection(conn, collection_id)["title"]

    response = client.post(f"/collections/{collection_id}/edit",
                           data={"title": "", "description": "Kept description"})

    page = response.get_data(as_text=True)
    assert response.status_code == 400
    assert "Enter a title for the collection." in page and "Kept description" in page
    assert get_collection(conn, collection_id)["title"] == original


def test_add_note_and_remove_a_place(client, conn, login):
    curator = _curator(conn, login)
    collection_id = new_collection(conn, curator)
    place_id = a_place(conn)

    client.post(f"/collections/{collection_id}/places", data={"place_id": place_id, "note": "Why"})
    [row] = collection_places(conn, collection_id, public_only=False)
    assert (row["place_id"], row["note"]) == (place_id, "Why")

    client.post(f"/collections/{collection_id}/places/{place_id}/note", data={"note": "Changed"})
    assert collection_places(conn, collection_id, public_only=False)[0]["note"] == "Changed"

    client.post(f"/collections/{collection_id}/places/{place_id}/remove")
    assert collection_places(conn, collection_id, public_only=False) == []


def test_adding_the_same_place_twice_shows_the_database_message(client, conn, login):
    curator = _curator(conn, login)
    collection_id = new_collection(conn, curator)
    place_id = a_place(conn)
    add_place(conn, collection_id, place_id, curator)

    page = client.post(f"/collections/{collection_id}/places",
                       data={"place_id": place_id, "note": "again"}).get_data(as_text=True)

    assert "That place is already in the collection." in page
    assert "again" in page


def test_adding_without_choosing_a_place_and_an_unknown_place_are_refused(client, conn, login):
    curator = _curator(conn, login)
    collection_id = new_collection(conn, curator)
    url = f"/collections/{collection_id}/places"

    assert "choose it first" in client.post(url, data={}).get_data(as_text=True)
    page = client.post(url, data={"place_id": "999999999"}).get_data(as_text=True)
    assert "refers to one that does not exist" in page


# --- report views ----------------------------------------------------------------------

def test_report_view_administration_flow(client, conn, login):
    admin = make_user(conn, "admin")
    name = unique("Report Sinema")
    make_place(conn, name, make_neighbourhood(conn), cinema_type(conn), reviewer_id=admin,
               exact=("1960-01-01", "1995-01-01"))
    start_unpublished(conn, "closed_cinemas", admin)
    login(admin)
    assert client.get("/admin/report-views").status_code == 200

    assert client.get("/collections/reports/closed_cinemas").status_code == 404

    client.post("/admin/report-views/closed_cinemas/publish")
    assert report_view(conn, "closed_cinemas")["is_published"] is True
    page = client.get("/collections/reports/closed_cinemas").get_data(as_text=True)
    assert name in page and "Cinema until" in page

    later = unique("Later Sinema")
    make_place(conn, later, make_neighbourhood(conn), cinema_type(conn), reviewer_id=admin,
               exact=("1960-01-01", "1995-01-01"))
    assert later not in client.get("/collections/reports/closed_cinemas").get_data(as_text=True)
    client.post("/admin/report-views/closed_cinemas/refresh")
    assert later in client.get("/collections/reports/closed_cinemas").get_data(as_text=True)

    client.post("/admin/report-views/closed_cinemas/drop")
    assert report_view(conn, "closed_cinemas")["is_published"] is False
    assert client.get("/collections/reports/closed_cinemas").status_code == 404


def test_report_view_errors_are_shown_on_the_admin_page(client, conn, login):
    admin = make_user(conn, "admin")
    start_published(conn, "closed_cinemas", admin)
    start_unpublished(conn, "type_trend", admin)
    login(admin)

    twice = client.post("/admin/report-views/closed_cinemas/publish", follow_redirects=True)
    assert "is already published" in twice.get_data(as_text=True)
    refresh = client.post("/admin/report-views/type_trend/refresh", follow_redirects=True)
    assert "is not published, so it cannot be refreshed" in refresh.get_data(as_text=True)
    assert client.post("/admin/report-views/closed_cinemas/vanish").status_code == 404


def test_unknown_report_view_is_404(client):
    assert client.get("/collections/reports/no_such_view").status_code == 404


def test_curator_cannot_open_or_change_report_views(client, conn, login):
    login(make_user(conn, "curator"))
    assert client.get("/admin/report-views").status_code == 403
    assert client.post("/admin/report-views/closed_cinemas/drop").status_code == 403
