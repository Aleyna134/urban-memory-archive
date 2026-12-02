"""The place forms (add, edit, history rows, details) through the Flask routes."""
from __future__ import annotations

from helpers import (
    make_neighbourhood,
    make_place,
    make_place_type,
    make_user,
    merge_places,
    unique,
)

LIFETIME = ("1970-01-01", "1990-01-01")


def new_place_form(neighbourhood_id, type_id, name=None, **overrides) -> dict:
    form = {
        "description": "A cinema on the main street.",
        "lifetime_mode": "exact", "lifetime_start": LIFETIME[0], "lifetime_end": LIFETIME[1],
        "same_period": "1",
        "name": name or unique("Cinema"),
        "name_mode": "exact",
        "neighbourhood_id": str(neighbourhood_id),
        "address_text": "Main street 1", "latitude": "39.92", "longitude": "32.85",
        "address_mode": "exact",
        "place_type_id": str(type_id),
        "type_mode": "exact",
    }
    return form | overrides


def exact_name_form(name, start, end, **extra) -> dict:
    return {"name": name, "name_mode": "exact", "name_start": start, "name_end": end} | extra


def count(conn, table, **where) -> int:
    clause = " AND ".join(f"{column} = %s" for column in where)
    return conn.execute(f"SELECT count(*) AS n FROM {table} WHERE {clause}",
                        tuple(where.values())).fetchone()["n"]


def own_place(conn, user_id, approved_by=None, name=None) -> int:
    return make_place(conn, name or unique("Place"), make_neighbourhood(conn),
                      make_place_type(conn), exact=LIFETIME, created_by=user_id,
                      reviewer_id=approved_by)


def test_creating_a_place_creates_name_address_and_type_and_leaves_it_pending(client, conn, login):
    user_id = make_user(conn)
    login(user_id)
    neighbourhood_id = make_neighbourhood(conn)
    type_id = make_place_type(conn)
    name = unique("Cinema")
    assert client.get("/places/new").status_code == 200
    response = client.post("/places/new", data=new_place_form(neighbourhood_id, type_id, name))
    assert response.status_code == 302
    place = conn.execute(
        "SELECT place_id, status, review_status FROM place WHERE created_by = %s", (user_id,)
    ).fetchone()
    assert (place["status"], place["review_status"]) == ("active", "pending")
    assert response.headers["Location"].endswith(f"/places/{place['place_id']}/edit")
    assert count(conn, "place_name", place_id=place["place_id"], name=name) == 1
    assert count(conn, "place_address", place_id=place["place_id"],
                 neighbourhood_id=neighbourhood_id) == 1
    assert count(conn, "place_type_assignment", place_id=place["place_id"],
                 place_type_id=type_id) == 1
    assert b"awaits review" in client.get(response.headers["Location"]).data


def test_failed_creation_creates_nothing_and_keeps_the_input(client, conn, login):
    user_id = make_user(conn)
    login(user_id)
    form = new_place_form(make_neighbourhood(conn), make_place_type(conn), name="Kept name",
                          name_start=LIFETIME[0], name_end=LIFETIME[1],
                          address_start=LIFETIME[0], address_end=LIFETIME[1],
                          type_mode="uncertain",
                          type_start_earliest="1990-01-01", type_start_latest="1980-01-01")
    del form["same_period"]
    response = client.post("/places/new", data=form)
    assert response.status_code == 200
    assert b"The period is not valid" in response.data
    assert b"Kept name" in response.data
    assert b"1990-01-01" in response.data
    assert count(conn, "place", created_by=user_id) == 0


def test_overlapping_primary_name_is_refused_and_the_alias_accepted(client, conn, login):
    user_id = make_user(conn)
    login(user_id)
    place_id = own_place(conn, user_id)
    before = count(conn, "place_name", place_id=place_id)
    refused = client.post(f"/places/{place_id}/names",
                          data=exact_name_form("Other name", "1980-01-01", "2000-01-01"))
    assert refused.status_code == 200
    assert b"primary name that is certain in that period" in refused.data
    assert b"Other name" in refused.data
    assert count(conn, "place_name", place_id=place_id) == before
    accepted = client.post(f"/places/{place_id}/names",
                           data=exact_name_form("Other name", "1980-01-01", "2000-01-01",
                                                alias="1"))
    assert accepted.status_code == 302
    assert count(conn, "place_name", place_id=place_id, is_primary=False) == 1


def test_earliest_after_latest_shows_the_period_message(client, conn, login):
    user_id = make_user(conn)
    login(user_id)
    place_id = own_place(conn, user_id)
    response = client.post(f"/places/{place_id}/names", data={
        "name": "Late name", "alias": "1", "name_mode": "uncertain",
        "name_start_earliest": "1990-01-01", "name_start_latest": "1980-01-01",
    })
    assert response.status_code == 200
    assert b"The period is not valid" in response.data
    assert count(conn, "place_name", place_id=place_id, name="Late name") == 0


def test_edits_on_a_merged_place_are_rejected_by_the_database(client, conn, login):
    curator_id = make_user(conn, "curator")
    login(curator_id)
    source = own_place(conn, None, approved_by=curator_id, name="Source place")
    target = own_place(conn, None, approved_by=curator_id, name="Target place")
    merge_places(conn, source, target, curator_id)
    description = conn.execute("SELECT description FROM place WHERE place_id = %s",
                               (source,)).fetchone()["description"]

    lifetime = client.post(f"/places/{source}/edit", data={
        "description": "Changed", "lifetime_mode": "exact",
        "lifetime_start": "1960-01-01", "lifetime_end": "1961-01-01"})
    assert lifetime.status_code == 200
    assert b"merged into another place and is frozen" in lifetime.data
    assert b"Changed" in lifetime.data

    added = client.post(f"/places/{source}/names",
                        data=exact_name_form("Late name", "1960-01-01", "1961-01-01"))
    assert b"merged into another place and is frozen" in added.data
    assert count(conn, "place_name", place_id=source) == 0
    assert conn.execute("SELECT description FROM place WHERE place_id = %s",
                        (source,)).fetchone()["description"] == description


def test_the_edit_page_of_a_merged_place_leads_to_its_target(client, conn, login):
    curator_id = make_user(conn, "curator")
    login(curator_id)
    source = own_place(conn, None, approved_by=curator_id)
    target = own_place(conn, None, approved_by=curator_id)
    merge_places(conn, source, target, curator_id)
    response = client.get(f"/places/{source}/edit")
    assert response.status_code == 302
    assert response.headers["Location"].endswith(f"/places/{target}")


def test_who_may_edit(client, conn, login):
    owner_id = make_user(conn)
    other_id = make_user(conn)
    curator_id = make_user(conn, "curator")
    pending = own_place(conn, owner_id)
    approved = own_place(conn, owner_id, approved_by=curator_id)
    form = {"description": "x", "lifetime_mode": "unknown"}

    login(other_id)
    assert client.get(f"/places/{pending}/edit").status_code == 403
    assert client.post(f"/places/{pending}/edit", data=form).status_code == 403

    login(owner_id)
    assert client.get(f"/places/{pending}/edit").status_code == 200
    assert client.post(f"/places/{pending}/edit", data=form).status_code == 302
    assert client.get(f"/places/{approved}/edit").status_code == 403
    assert client.post(f"/places/{approved}/names", data={"name": "N"}).status_code == 403

    login(curator_id)
    assert client.get(f"/places/{approved}/edit").status_code == 200
    assert client.post(f"/places/{approved}/edit", data=form).status_code == 302
    assert conn.execute("SELECT description FROM place WHERE place_id = %s",
                        (approved,)).fetchone()["description"] == "x"


def test_anonymous_visitors_are_sent_to_the_login_page(client, conn):
    place_id = own_place(conn, make_user(conn))
    for path in ("/places/new", "/places/mine", f"/places/{place_id}/edit"):
        response = client.get(path)
        assert response.status_code == 302
        assert "/login" in response.headers["Location"]
    assert client.post(f"/places/{place_id}/names", data={"name": "N"}).status_code == 302


def test_rows_of_another_place_are_not_found(client, conn, login):
    user_id = make_user(conn)
    login(user_id)
    mine = own_place(conn, user_id)
    other = own_place(conn, user_id)
    foreign_name = conn.execute("SELECT place_name_id FROM place_name WHERE place_id = %s",
                                (other,)).fetchone()["place_name_id"]
    assert client.get(f"/places/{mine}/names/{foreign_name}/edit").status_code == 404
    assert client.post(f"/places/{mine}/names/{foreign_name}/edit",
                       data={"name": "X"}).status_code == 404
    assert client.post(f"/places/{mine}/names/{foreign_name}/delete").status_code == 404
    assert count(conn, "place_name", place_id=other) == 1


def test_editing_and_deleting_history_rows(client, conn, login):
    user_id = make_user(conn)
    login(user_id)
    place_id = own_place(conn, user_id)
    neighbourhood_id = make_neighbourhood(conn)
    new_type = make_place_type(conn)
    ids = conn.execute(
        "SELECT (SELECT place_name_id FROM place_name WHERE place_id = %(p)s) AS n, "
        "(SELECT place_address_id FROM place_address WHERE place_id = %(p)s) AS a, "
        "(SELECT place_type_assignment_id FROM place_type_assignment WHERE place_id = %(p)s) AS t",
        {"p": place_id}).fetchone()

    assert client.get(f"/places/{place_id}/names/{ids['n']}/edit").status_code == 200
    renamed = client.post(f"/places/{place_id}/names/{ids['n']}/edit",
                          data=exact_name_form("Renamed", *LIFETIME))
    assert renamed.status_code == 302
    assert count(conn, "place_name", place_id=place_id, name="Renamed") == 1

    page = client.get(f"/places/{place_id}/addresses/{ids['a']}/edit")
    assert page.status_code == 200
    assert b"leaflet" in page.data
    moved = client.post(f"/places/{place_id}/addresses/{ids['a']}/edit", data={
        "neighbourhood_id": str(neighbourhood_id), "latitude": "39.9", "longitude": "32.8",
        "address_mode": "exact", "address_start": LIFETIME[0], "address_end": LIFETIME[1]})
    assert moved.status_code == 302
    assert count(conn, "place_address", place_id=place_id, neighbourhood_id=neighbourhood_id) == 1
    bad_coordinates = client.post(f"/places/{place_id}/addresses/{ids['a']}/edit", data={
        "neighbourhood_id": str(neighbourhood_id), "latitude": "95", "longitude": "32.8",
        "address_mode": "unknown"})
    assert bad_coordinates.status_code == 200
    assert b'class="form-error"' in bad_coordinates.data

    retyped = client.post(f"/places/{place_id}/types/{ids['t']}/edit", data={
        "place_type_id": str(new_type), "type_mode": "exact",
        "type_start": LIFETIME[0], "type_end": LIFETIME[1]})
    assert retyped.status_code == 302
    assert count(conn, "place_type_assignment", place_id=place_id, place_type_id=new_type) == 1

    for kind, row_id, table in (("names", ids["n"], "place_name"),
                                ("addresses", ids["a"], "place_address"),
                                ("types", ids["t"], "place_type_assignment")):
        assert client.post(f"/places/{place_id}/{kind}/{row_id}/delete").status_code == 302
        assert count(conn, table, place_id=place_id) == 0


def test_details_are_saved_and_a_wrong_value_is_explained(client, conn, login):
    curator_id = make_user(conn, "curator")
    admin_id = make_user(conn, "admin")
    login(curator_id)
    type_code = unique("cinema")
    type_id = make_place_type(conn, code=type_code)
    field = conn.execute(
        "SELECT field_id, column_name FROM detail_field_catalog "
        "WHERE data_type = 'integer' ORDER BY field_id LIMIT 1").fetchone()
    conn.execute("SELECT add_detail_field(%s, %s, %s)", (type_id, field["field_id"], admin_id))
    place_id = make_place(conn, unique("Place"), make_neighbourhood(conn), type_id, exact=LIFETIME)
    key = f"detail_{field['field_id']}"

    page = client.get(f"/places/{place_id}/edit")
    assert page.status_code == 200
    assert f'name="{key}"'.encode() in page.data
    assert b'type="number"' in page.data

    saved = client.post(f"/places/{place_id}/details", data={key: "3"})
    assert saved.status_code == 302
    assert conn.execute(
        f"SELECT {field['column_name']} AS value FROM place_detail_{type_code} "
        "WHERE place_id = %s", (place_id,)).fetchone()["value"] == 3

    refused = client.post(f"/places/{place_id}/details", data={key: "twelve"})
    assert refused.status_code == 200
    assert b"wrong type" in refused.data
    assert b"twelve" in refused.data
    cleared = client.post(f"/places/{place_id}/details", data={key: ""})
    assert cleared.status_code == 302
    assert conn.execute(
        f"SELECT {field['column_name']} AS value FROM place_detail_{type_code} "
        "WHERE place_id = %s", (place_id,)).fetchone()["value"] is None


def test_my_places_lists_only_the_users_own(client, conn, login):
    user_id = make_user(conn)
    other_id = make_user(conn)
    curator_id = make_user(conn, "curator")
    mine = own_place(conn, user_id, name="Mine pending")
    approved = own_place(conn, user_id, approved_by=curator_id, name="Mine approved")
    own_place(conn, other_id, name="Someone else's")
    login(user_id)
    page = client.get("/places/mine")
    assert page.status_code == 200
    assert b"Mine pending" in page.data
    assert b"Mine approved" in page.data
    assert b"Someone else" not in page.data
    assert f"/places/{mine}/edit".encode() in page.data
    assert f"/places/{approved}/edit".encode() not in page.data


def test_my_places_links_a_merged_place_to_its_target(client, conn, login):
    curator_id = make_user(conn, "curator")
    login(curator_id)
    source = own_place(conn, curator_id, approved_by=curator_id, name="Absorbed")
    target = own_place(conn, curator_id, approved_by=curator_id, name="Survivor")
    merge_places(conn, source, target, curator_id)
    page = client.get("/places/mine")
    assert f"/places/{target}".encode() in page.data
    assert f"/places/{source}/edit".encode() not in page.data
