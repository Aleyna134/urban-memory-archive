"""The admin pages for place types and their detail fields, through the Flask routes."""
from __future__ import annotations

from helpers import make_place_type, make_user, unique


def admin_session(conn, login):
    login(make_user(conn, "admin"))


def catalog_field(conn) -> dict:
    return conn.execute(
        "SELECT field_id, column_name, label FROM detail_field_catalog ORDER BY field_id LIMIT 1"
    ).fetchone()


def columns_of(conn, table: str) -> set[str]:
    rows = conn.execute(
        "SELECT column_name FROM information_schema.columns WHERE table_name = %s", (table,)
    ).fetchall()
    return {row["column_name"] for row in rows}


def test_pages_render_for_an_admin(client, conn, login):
    admin_session(conn, login)
    code = unique("kiosk")
    type_id = make_place_type(conn, code=code, name="Kiosk")
    listing = client.get("/place-types")
    assert listing.status_code == 200
    assert code.encode() in listing.data
    page = client.get(f"/place-types/{type_id}")
    assert page.status_code == 200
    assert b"Kiosk" in page.data
    assert catalog_field(conn)["label"].encode() in page.data


def test_curator_and_anonymous_visitors_are_refused(client, conn, login):
    type_id = make_place_type(conn)
    assert client.get("/place-types").status_code == 302
    login(make_user(conn, "curator"))
    assert client.get("/place-types").status_code == 403
    assert client.get(f"/place-types/{type_id}").status_code == 403
    assert client.post("/place-types", data={"code": "abc", "name": "Abc"}).status_code == 403
    assert client.post(f"/place-types/{type_id}/active", data={"is_active": "no"}).status_code == 403


def test_unknown_type_is_not_found(client, conn, login):
    admin_session(conn, login)
    assert client.get("/place-types/2147483000").status_code == 404
    assert client.post("/place-types/2147483000/rename", data={"name": "X"}).status_code == 404
    assert client.post("/place-types/2147483000/active", data={"is_active": "no"}).status_code == 404


def test_adding_a_type(client, conn, login):
    admin_session(conn, login)
    code = unique("bookshop")
    response = client.post("/place-types", data={"code": code, "name": "Bookshop"})
    assert response.status_code == 302
    row = conn.execute("SELECT name, is_active FROM place_type WHERE code = %s", (code,)).fetchone()
    assert row == {"name": "Bookshop", "is_active": True}


def test_a_bad_code_shows_the_message_and_keeps_the_input(client, conn, login):
    admin_session(conn, login)
    response = client.post("/place-types", data={"code": "Bad Code", "name": "Some name"})
    assert response.status_code == 200
    assert b"starts with a lowercase letter" in response.data
    assert b'value="Bad Code"' in response.data
    assert b'value="Some name"' in response.data
    assert conn.execute("SELECT 1 FROM place_type WHERE name = 'Some name'").fetchone() is None


def test_a_duplicate_code_and_a_blank_name_are_refused(client, conn, login):
    admin_session(conn, login)
    code = unique("dup")
    make_place_type(conn, code=code)
    duplicate = client.post("/place-types", data={"code": code, "name": "Again"})
    assert b"already exists" in duplicate.data
    blank = client.post("/place-types", data={"code": unique("blank"), "name": "  "})
    assert b"Enter a name for the place type." in blank.data


def test_adding_a_field_creates_the_column(client, conn, login):
    admin_session(conn, login)
    code = unique("hall")
    type_id = make_place_type(conn, code=code)
    field = catalog_field(conn)
    assert columns_of(conn, f"place_detail_{code}") == set()

    response = client.post(f"/place-types/{type_id}/fields", data={"field_id": field["field_id"]})

    assert response.status_code == 302
    assert field["column_name"] in columns_of(conn, f"place_detail_{code}")
    page = client.get(f"/place-types/{type_id}")
    assert f"place_detail_{code}".encode() in page.data
    assert field["column_name"].encode() in page.data


def test_a_field_outside_the_catalog_creates_nothing(client, conn, login):
    admin_session(conn, login)
    code = unique("hall")
    type_id = make_place_type(conn, code=code)
    response = client.post(f"/place-types/{type_id}/fields", data={"field_id": "2147483000"})
    assert response.status_code == 200
    assert b"form-error" in response.data
    assert columns_of(conn, f"place_detail_{code}") == set()
    assert conn.execute("SELECT count(*) AS n FROM place_type_detail_field WHERE place_type_id = %s",
                        (type_id,)).fetchone()["n"] == 0


def test_a_column_name_is_not_a_field_id(client, conn, login):
    admin_session(conn, login)
    type_id = make_place_type(conn)
    response = client.post(f"/place-types/{type_id}/fields", data={"field_id": "screen_count; DROP TABLE place"})
    assert b"Choose a field from the list." in response.data


def test_adding_the_same_field_twice_and_to_a_deactivated_type_is_refused(client, conn, login):
    admin_session(conn, login)
    type_id = make_place_type(conn)
    field_id = catalog_field(conn)["field_id"]
    client.post(f"/place-types/{type_id}/fields", data={"field_id": field_id})
    twice = client.post(f"/place-types/{type_id}/fields", data={"field_id": field_id})
    assert twice.status_code == 200
    assert b"form-error" in twice.data

    other = make_place_type(conn)
    client.post(f"/place-types/{other}/active", data={"is_active": "no"})
    refused = client.post(f"/place-types/{other}/fields", data={"field_id": field_id})
    assert refused.status_code == 200
    assert b"form-error" in refused.data
    assert conn.execute("SELECT count(*) AS n FROM place_type_detail_field WHERE place_type_id = %s",
                        (other,)).fetchone()["n"] == 0


def test_rename_and_deactivate(client, conn, login):
    admin_session(conn, login)
    code = unique("depot")
    type_id = make_place_type(conn, code=code, name="Depot")

    assert client.post(f"/place-types/{type_id}/rename", data={"name": "Warehouse"}).status_code == 302
    row = conn.execute("SELECT code, name FROM place_type WHERE place_type_id = %s", (type_id,)).fetchone()
    assert row == {"code": code, "name": "Warehouse"}

    blank = client.post(f"/place-types/{type_id}/rename", data={"name": ""})
    assert b"Enter a name for the place type." in blank.data

    assert client.post(f"/place-types/{type_id}/active", data={"is_active": "no"}).status_code == 302
    assert conn.execute("SELECT is_active FROM place_type WHERE place_type_id = %s",
                        (type_id,)).fetchone()["is_active"] is False
    client.post(f"/place-types/{type_id}/active", data={"is_active": "yes"})
    assert conn.execute("SELECT is_active FROM place_type WHERE place_type_id = %s",
                        (type_id,)).fetchone()["is_active"] is True
