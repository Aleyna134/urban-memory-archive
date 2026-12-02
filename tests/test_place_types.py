"""Query tests for place types and subtype detail fields (app/sql/place_types/).

Every test makes its own place types, users and neighbourhoods with random
codes and names, so it neither depends on the seed data nor waits on a row
with the same unique key that another open transaction has inserted. Adding a
field runs CREATE TABLE / ALTER TABLE; DDL is transactional in PostgreSQL, so
the test's rollback removes those tables and columns too.
"""
from __future__ import annotations

import uuid

import psycopg.errors as pg

from app import db
from tests.helpers import (add_address, add_name, add_type, make_bare_place, make_neighbourhood,
                           make_place, make_place_type, make_user, rejected)

TYPE_COLUMNS = ["place_type_id", "code", "name", "is_active", "detail_table",
                "place_count", "field_count"]
FIELD_COLUMNS = ["field_id", "column_name", "data_type", "label"]


def fresh_code() -> str:
    return "t_" + uuid.uuid4().hex[:16]


def fresh_type(conn) -> int:
    return make_place_type(conn, code=fresh_code())


def fresh_user(conn, role) -> int:
    return make_user(conn, role=role, username=f"{role}_{uuid.uuid4().hex[:12]}")


def fresh_neighbourhood(conn) -> int:
    return make_neighbourhood(conn, name="Neighbourhood " + uuid.uuid4().hex[:12])


def catalog_field(conn, place_type_id, column_name) -> int:
    """field_id of a catalog field, looked up through the "add field" list."""
    rows = db.fetch_all("place_types/list_available_fields", conn=conn, place_type_id=place_type_id)
    return next(r["field_id"] for r in rows if r["column_name"] == column_name)


def add_field(conn, place_type_id, field_id, actor_id):
    return db.fetch_one("place_types/add_detail_field", conn=conn, place_type_id=place_type_id,
                        field_id=field_id, actor_id=actor_id)


def set_detail(conn, place_id, place_type_id, field_id, value):
    db.execute("place_types/set_place_detail", conn=conn, place_id=place_id,
               place_type_id=place_type_id, field_id=field_id, value=value)


def details(conn, place_id, place_type_id) -> dict:
    rows = db.fetch_all("place_types/get_place_details", conn=conn,
                        place_id=place_id, place_type_id=place_type_id)
    return {r["column_name"]: r["value"] for r in rows}


def get_type(conn, place_type_id):
    return db.fetch_one("place_types/get_type", conn=conn, place_type_id=place_type_id)


def listed_type(conn, place_type_id):
    rows = db.fetch_all("place_types/list_types", conn=conn)
    return next(r for r in rows if r["place_type_id"] == place_type_id)


def place_of_type(conn, place_type_id) -> int:
    return make_place(conn, "Test place", fresh_neighbourhood(conn), place_type_id,
                      exact=("1970-01-01", None))


# --- type rows -----------------------------------------------------------------

def test_insert_type_creates_an_active_type_without_detail_table(conn):
    code = fresh_code()
    row = db.fetch_one("place_types/insert_type", conn=conn, code=code, name="Bookshop")

    assert list(row) == ["place_type_id"]
    created = get_type(conn, row["place_type_id"])
    assert created == {"place_type_id": row["place_type_id"], "code": code, "name": "Bookshop",
                       "is_active": True, "detail_table": None}


def test_badly_shaped_codes_are_refused(conn):
    for code in ("Cinema", "old cinema", "c", "1cinema", "x" * 32):
        with rejected(conn, pg.CheckViolation):
            db.fetch_one("place_types/insert_type", conn=conn, code=code, name="Bad")


def test_duplicate_code_is_refused(conn):
    code = fresh_code()
    db.fetch_one("place_types/insert_type", conn=conn, code=code, name="First")

    with rejected(conn, pg.UniqueViolation):
        db.fetch_one("place_types/insert_type", conn=conn, code=code, name="Second")


def test_rename_changes_only_the_name(conn):
    admin = fresh_user(conn, "admin")
    type_id = fresh_type(conn)
    add_field(conn, type_id, catalog_field(conn, type_id, "screen_count"), admin)
    before = get_type(conn, type_id)

    row = db.fetch_one("place_types/rename_type", conn=conn, place_type_id=type_id,
                       name="Open-air cinema")

    assert row == {"place_type_id": type_id, "code": before["code"], "name": "Open-air cinema"}
    after = get_type(conn, type_id)
    assert after["code"] == before["code"]
    assert after["detail_table"] == before["detail_table"] == "place_detail_" + before["code"]


def test_rename_of_a_missing_type_returns_no_row(conn):
    assert db.fetch_one("place_types/rename_type", conn=conn, place_type_id=-1, name="X") is None


def test_deactivated_type_stays_listed_for_admins_and_on_its_places(conn):
    type_id = fresh_type(conn)
    place_id = place_of_type(conn, type_id)

    row = db.fetch_one("place_types/set_type_active", conn=conn, place_type_id=type_id,
                       is_active=False)

    assert row["is_active"] is False
    assert listed_type(conn, type_id)["is_active"] is False
    assert listed_type(conn, type_id)["place_count"] == 1
    choosable = db.fetch_all("core/list_place_types", conn=conn, include_inactive=False)
    assert type_id not in [r["place_type_id"] for r in choosable]
    assert conn.execute(
        "SELECT place_type_id FROM place_current WHERE place_id = %s", (place_id,)
    ).fetchone()["place_type_id"] == type_id

    db.fetch_one("place_types/set_type_active", conn=conn, place_type_id=type_id, is_active=True)
    assert get_type(conn, type_id)["is_active"] is True


def test_list_types_counts_current_places_and_fields(conn):
    admin = fresh_user(conn, "admin")
    type_id = fresh_type(conn)
    other_type_id = fresh_type(conn)
    place_of_type(conn, type_id)
    place_of_type(conn, type_id)
    # had the type until 1990, then changed: counted under its current type only
    changed = make_bare_place(conn, exact=("1970-01-01", None))
    add_name(conn, changed, "Changed place", exact=("1970-01-01", None))
    add_address(conn, changed, fresh_neighbourhood(conn), exact=("1970-01-01", None))
    add_type(conn, changed, type_id, exact=("1970-01-01", "1990-01-01"))
    add_type(conn, changed, other_type_id, exact=("1990-01-01", None))
    add_field(conn, type_id, catalog_field(conn, type_id, "screen_count"), admin)
    add_field(conn, type_id, catalog_field(conn, type_id, "has_stage"), admin)

    rows = db.fetch_all("place_types/list_types", conn=conn)

    assert list(rows[0]) == TYPE_COLUMNS
    listed = listed_type(conn, type_id)
    assert listed["place_count"] == 2
    assert listed["field_count"] == 2
    assert listed_type(conn, other_type_id)["place_count"] == 1
    assert listed_type(conn, other_type_id)["field_count"] == 0


# --- adding detail fields ------------------------------------------------------

def test_adding_a_field_creates_the_column(conn):
    admin = fresh_user(conn, "admin")
    type_id = fresh_type(conn)
    code = get_type(conn, type_id)["code"]

    row = add_field(conn, type_id, catalog_field(conn, type_id, "screen_count"), admin)

    assert row == {"detail_table": "place_detail_" + code}
    column = conn.execute(
        "SELECT data_type FROM information_schema.columns "
        "WHERE table_schema = current_schema() AND table_name = %s AND column_name = 'screen_count'",
        ("place_detail_" + code,),
    ).fetchone()
    assert column == {"data_type": "integer"}
    assert get_type(conn, type_id)["detail_table"] == "place_detail_" + code


def test_field_lists_move_the_field_from_available_to_defined(conn):
    admin_name = "admin_" + uuid.uuid4().hex[:8]
    admin = make_user(conn, role="admin", username=admin_name)
    type_id = fresh_type(conn)
    available_before = db.fetch_all("place_types/list_available_fields", conn=conn,
                                    place_type_id=type_id)
    assert db.fetch_all("place_types/list_type_fields", conn=conn, place_type_id=type_id) == []
    field_id = catalog_field(conn, type_id, "specialty")

    add_field(conn, type_id, field_id, admin)

    available = db.fetch_all("place_types/list_available_fields", conn=conn, place_type_id=type_id)
    assert list(available[0]) == FIELD_COLUMNS
    assert len(available) == len(available_before) - 1
    assert field_id not in [r["field_id"] for r in available]
    defined = db.fetch_all("place_types/list_type_fields", conn=conn, place_type_id=type_id)
    assert list(defined[0]) == FIELD_COLUMNS + ["added_at", "added_by_username"]
    assert [(r["field_id"], r["column_name"], r["data_type"], r["added_by_username"])
            for r in defined] == [(field_id, "specialty", "text", admin_name)]


def test_field_id_not_in_the_catalog_is_refused(conn):
    admin = fresh_user(conn, "admin")
    type_id = fresh_type(conn)

    with rejected(conn, pg.ForeignKeyViolation):
        add_field(conn, type_id, -1, admin)
    assert get_type(conn, type_id)["detail_table"] is None


def test_non_admin_cannot_add_a_field(conn):
    curator = fresh_user(conn, "curator")
    type_id = fresh_type(conn)

    with rejected(conn, pg.InsufficientPrivilege):
        add_field(conn, type_id, catalog_field(conn, type_id, "screen_count"), curator)
    assert db.fetch_all("place_types/list_type_fields", conn=conn, place_type_id=type_id) == []


def test_same_field_twice_is_refused(conn):
    admin = fresh_user(conn, "admin")
    type_id = fresh_type(conn)
    field_id = catalog_field(conn, type_id, "screen_count")
    add_field(conn, type_id, field_id, admin)

    with rejected(conn, pg.UniqueViolation):
        add_field(conn, type_id, field_id, admin)


def test_deactivated_type_cannot_get_a_new_field(conn):
    admin = fresh_user(conn, "admin")
    type_id = fresh_type(conn)
    field_id = catalog_field(conn, type_id, "screen_count")
    db.fetch_one("place_types/set_type_active", conn=conn, place_type_id=type_id, is_active=False)

    with rejected(conn, pg.CheckViolation):
        add_field(conn, type_id, field_id, admin)


# --- detail values -------------------------------------------------------------

def test_detail_values_round_trip_as_text(conn):
    admin = fresh_user(conn, "admin")
    type_id = fresh_type(conn)
    fields = {name: catalog_field(conn, type_id, name)
              for name in ("screen_count", "has_stage", "specialty", "seat_capacity")}
    for field_id in fields.values():
        add_field(conn, type_id, field_id, admin)
    place_id = place_of_type(conn, type_id)

    assert details(conn, place_id, type_id) == dict.fromkeys(fields)

    set_detail(conn, place_id, type_id, fields["screen_count"], "3")
    set_detail(conn, place_id, type_id, fields["has_stage"], "true")
    set_detail(conn, place_id, type_id, fields["specialty"], "Art-house films")

    rows = db.fetch_all("place_types/get_place_details", conn=conn,
                        place_id=place_id, place_type_id=type_id)
    assert list(rows[0]) == FIELD_COLUMNS + ["value"]
    assert [r["label"] for r in rows] == sorted(r["label"] for r in rows)
    assert details(conn, place_id, type_id) == {
        "screen_count": "3", "has_stage": "true",
        "specialty": "Art-house films", "seat_capacity": None,
    }

    # the text read back is accepted again unchanged, and NULL clears a value
    shown = details(conn, place_id, type_id)
    set_detail(conn, place_id, type_id, fields["screen_count"], shown["screen_count"])
    set_detail(conn, place_id, type_id, fields["has_stage"], None)
    assert details(conn, place_id, type_id)["screen_count"] == "3"
    assert details(conn, place_id, type_id)["has_stage"] is None

    # a number passed instead of a string is taken as its text
    set_detail(conn, place_id, type_id, fields["seat_capacity"], 450)
    assert details(conn, place_id, type_id)["seat_capacity"] == "450"


def test_type_without_fields_has_no_detail_rows(conn):
    type_id = fresh_type(conn)
    place_id = place_of_type(conn, type_id)

    assert details(conn, place_id, type_id) == {}


def test_value_of_the_wrong_type_is_refused(conn):
    admin = fresh_user(conn, "admin")
    type_id = fresh_type(conn)
    screens = catalog_field(conn, type_id, "screen_count")
    stage = catalog_field(conn, type_id, "has_stage")
    add_field(conn, type_id, screens, admin)
    add_field(conn, type_id, stage, admin)
    place_id = place_of_type(conn, type_id)

    with rejected(conn, pg.InvalidTextRepresentation):
        set_detail(conn, place_id, type_id, screens, "twelve")
    with rejected(conn, pg.InvalidTextRepresentation):
        set_detail(conn, place_id, type_id, stage, "maybe")
    assert details(conn, place_id, type_id) == {"screen_count": None, "has_stage": None}


def test_detail_for_a_place_that_never_had_the_type_is_refused(conn):
    admin = fresh_user(conn, "admin")
    type_id = fresh_type(conn)
    field_id = catalog_field(conn, type_id, "screen_count")
    add_field(conn, type_id, field_id, admin)
    place_id = place_of_type(conn, fresh_type(conn))

    with rejected(conn, pg.CheckViolation):
        set_detail(conn, place_id, type_id, field_id, "2")


def test_detail_for_a_field_the_type_does_not_have_is_refused(conn):
    type_id = fresh_type(conn)
    place_id = place_of_type(conn, type_id)

    with rejected(conn, pg.ForeignKeyViolation):
        set_detail(conn, place_id, type_id, catalog_field(conn, type_id, "screen_count"), "2")


def test_former_type_keeps_its_details(conn):
    admin = fresh_user(conn, "admin")
    cinema = fresh_type(conn)
    arcade = fresh_type(conn)
    field_id = catalog_field(conn, cinema, "screen_count")
    add_field(conn, cinema, field_id, admin)
    place_id = make_bare_place(conn, exact=("1960-01-01", None))
    add_type(conn, place_id, cinema, exact=("1960-01-01", "1995-01-01"))
    add_type(conn, place_id, arcade, exact=("1995-01-01", None))

    set_detail(conn, place_id, cinema, field_id, "2")

    assert details(conn, place_id, cinema) == {"screen_count": "2"}
