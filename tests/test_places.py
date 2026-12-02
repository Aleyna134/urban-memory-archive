"""Query tests for adding and editing a place and its history (app/sql/places/).

Every test builds its own users, neighbourhoods, types and places, and the
rows are rolled back afterwards. The rules under test are enforced by the
database (CHECK and EXCLUDE constraints, triggers); the queries only pass the
values through, so each rejection is the database's own error class.
"""
from __future__ import annotations

import datetime as dt

import psycopg
import psycopg.errors as pg
import pytest

from app import db
from tests.helpers import (
    add_address,
    add_name,
    add_type,
    make_neighbourhood,
    make_place,
    make_place_type,
    make_user,
    merge_places,
    period,
    rejected,
    unique,
)

PERIOD_COLUMNS = ["valid_period", "start_earliest", "start_latest",
                  "end_earliest", "end_latest", "is_ongoing"]


# --- calling the queries ------------------------------------------------------

def insert_place(conn, created_by, description=None, **period_args) -> int:
    return db.fetch_one("places/insert_place", conn=conn, created_by=created_by,
                        description=description, **period(**period_args))["place_id"]


def update_place(conn, place_id, description=None, **period_args):
    return db.fetch_one("places/update_place", conn=conn, place_id=place_id,
                        description=description, **period(**period_args))


def get_place(conn, place_id):
    return db.fetch_one("places/get_place", conn=conn, place_id=place_id)


def insert_name(conn, place_id, name, is_primary=True, created_by=None, **period_args) -> int:
    return db.fetch_one("places/insert_name", conn=conn, place_id=place_id, name=name,
                        is_primary=is_primary, created_by=created_by,
                        **period(**period_args))["place_name_id"]


def update_name(conn, place_name_id, place_id, name, is_primary=True, **period_args):
    return db.fetch_one("places/update_name", conn=conn, place_name_id=place_name_id,
                        place_id=place_id, name=name, is_primary=is_primary,
                        **period(**period_args))


def insert_address(conn, place_id, neighbourhood_id, latitude=39.9208, longitude=32.8541,
                   address_text=None, created_by=None, **period_args) -> int:
    return db.fetch_one("places/insert_address", conn=conn, place_id=place_id,
                        neighbourhood_id=neighbourhood_id, latitude=latitude,
                        longitude=longitude, address_text=address_text,
                        created_by=created_by, **period(**period_args))["place_address_id"]


def update_address(conn, place_address_id, place_id, neighbourhood_id, latitude=39.9208,
                   longitude=32.8541, address_text=None, **period_args):
    return db.fetch_one("places/update_address", conn=conn, place_address_id=place_address_id,
                        place_id=place_id, neighbourhood_id=neighbourhood_id,
                        latitude=latitude, longitude=longitude, address_text=address_text,
                        **period(**period_args))


def insert_type(conn, place_id, place_type_id, created_by=None, **period_args) -> int:
    return db.fetch_one("places/insert_type", conn=conn, place_id=place_id,
                        place_type_id=place_type_id, created_by=created_by,
                        **period(**period_args))["place_type_assignment_id"]


def update_type(conn, place_type_assignment_id, place_id, place_type_id, **period_args):
    return db.fetch_one("places/update_type", conn=conn,
                        place_type_assignment_id=place_type_assignment_id,
                        place_id=place_id, place_type_id=place_type_id,
                        **period(**period_args))


def names_of(conn, place_id) -> list[str]:
    return [r["name"] for r in db.fetch_all("places/list_names", conn=conn, place_id=place_id)]


@pytest.fixture
def world(conn):
    """A contributor, a curator, a neighbourhood and a type to build places with."""
    return {
        "contributor": make_user(conn),
        "curator": make_user(conn, role="curator"),
        "neighbourhood": make_neighbourhood(conn),
        "type": make_place_type(conn),
    }


@pytest.fixture
def merged_place(conn, world):
    """A pending place merged into another one; returns (source_id, target_id)."""
    target = make_place(conn, unique("Target"), world["neighbourhood"], world["type"],
                        exact=("1950-01-01", "1990-01-01"))
    source = make_place(conn, unique("Source"), world["neighbourhood"], world["type"],
                        exact=("1960-01-01", "1995-01-01"))
    merge_places(conn, source, target, world["curator"])
    return source, target


# --- creating a place ---------------------------------------------------------

def test_new_place_is_active_and_pending(conn, world):
    place_id = insert_place(conn, world["contributor"], "A cinema on the boulevard.",
                            exact=("1950-03-01", "1990-06-01"))

    row = get_place(conn, place_id)
    assert row["status"] == "active"
    assert row["review_status"] == "pending"
    assert row["merged_into_id"] is None
    assert row["created_by"] == world["contributor"]
    assert row["description"] == "A cinema on the boulevard."
    assert row["valid_period"].lower == dt.date(1950, 3, 1)
    assert row["valid_period"].upper == dt.date(1990, 6, 1)
    assert row["is_ongoing"] is False


def test_new_place_keeps_an_uncertain_lifetime_in_the_bound_columns(conn, world):
    place_id = insert_place(conn, world["contributor"],
                            start=("1980-01-01", "1989-12-31"), end=("2001-01-01", "2004-12-31"))

    row = get_place(conn, place_id)
    assert row["valid_period"] is None
    assert (row["start_earliest"], row["start_latest"]) == (dt.date(1980, 1, 1), dt.date(1989, 12, 31))
    assert (row["end_earliest"], row["end_latest"]) == (dt.date(2001, 1, 1), dt.date(2004, 12, 31))


def test_unknown_lifetime_and_blank_description_are_stored_as_null(conn, world):
    place_id = insert_place(conn, world["contributor"], "   ")

    row = get_place(conn, place_id)
    assert row["description"] is None
    assert [row[c] for c in PERIOD_COLUMNS] == [None, None, None, None, None, False]


def test_place_and_its_first_rows_are_created_in_one_transaction(conn, world):
    name = unique("Büyük Sinema")
    with conn.transaction():
        place_id = insert_place(conn, world["contributor"], exact=("1950-01-01", "1990-01-01"))
        insert_name(conn, place_id, name, created_by=world["contributor"],
                    exact=("1950-01-01", "1990-01-01"))
        insert_address(conn, place_id, world["neighbourhood"], 39.93, 32.85, "Atatürk Bulvarı",
                       created_by=world["contributor"], exact=("1950-01-01", "1990-01-01"))
        insert_type(conn, place_id, world["type"], created_by=world["contributor"],
                    exact=("1950-01-01", "1990-01-01"))

    row = get_place(conn, place_id)
    assert row["current_name"] == name
    assert row["current_place_type_id"] == world["type"]
    assert row["current_neighbourhood_id"] == world["neighbourhood"]
    assert row["current_address_text"] == "Atatürk Bulvarı"


def test_a_failure_on_the_last_insert_leaves_nothing_behind(conn, world):
    created = {}
    with pytest.raises(pg.CheckViolation):
        with conn.transaction():
            created["place"] = insert_place(conn, world["contributor"])
            insert_name(conn, created["place"], unique("Half-built"))
            insert_address(conn, created["place"], world["neighbourhood"])
            # start window reversed: the type row is refused
            insert_type(conn, created["place"], world["type"],
                        start=("1990-01-01", "1980-01-01"))

    place_id = created["place"]
    assert get_place(conn, place_id) is None
    assert db.fetch_all("places/list_names", conn=conn, place_id=place_id) == []
    assert db.fetch_all("places/list_addresses", conn=conn, place_id=place_id) == []
    assert db.fetch_all("places/list_types", conn=conn, place_id=place_id) == []


# --- reading a place ----------------------------------------------------------

def test_get_place_returns_the_documented_columns(conn, world):
    place_id = make_place(conn, unique("Name"), world["neighbourhood"], world["type"])

    row = get_place(conn, place_id)
    assert list(row) == [
        "place_id", "status", "merged_into_id", "review_status", "description",
        "created_by", "created_at", *PERIOD_COLUMNS,
        "current_name", "current_place_type_id", "current_type_name",
        "current_neighbourhood_id", "current_district", "current_neighbourhood_name",
        "current_address_text", "current_latitude", "current_longitude",
    ]


def test_get_place_shows_the_most_recent_name_type_and_neighbourhood(conn, world):
    old_nb, new_nb = world["neighbourhood"], make_neighbourhood(conn, district="Çankaya")
    cinema = make_place_type(conn, name="Cinema")
    arcade = make_place_type(conn, name="Shopping arcade")
    place_id = insert_place(conn, world["contributor"], exact=("1950-01-01", None))
    insert_name(conn, place_id, "Old name", exact=("1950-01-01", "1970-01-01"))
    insert_name(conn, place_id, "New name", exact=("1970-01-01", None))
    insert_address(conn, place_id, old_nb, exact=("1950-01-01", "1980-01-01"))
    insert_address(conn, place_id, new_nb, 39.91, 32.86, exact=("1980-01-01", None))
    insert_type(conn, place_id, cinema, exact=("1950-01-01", "2010-01-01"))
    insert_type(conn, place_id, arcade, exact=("2010-01-01", None))

    row = get_place(conn, place_id)
    assert row["current_name"] == "New name"
    assert (row["current_place_type_id"], row["current_type_name"]) == (arcade, "Shopping arcade")
    assert row["current_neighbourhood_id"] == new_nb
    assert row["current_district"] == "Çankaya"
    assert (row["current_latitude"], row["current_longitude"]) == (39.91, 32.86)


def test_get_place_works_for_a_place_without_history_rows(conn, world):
    place_id = insert_place(conn, world["contributor"])

    row = get_place(conn, place_id)
    assert row["current_name"] is None
    assert row["current_place_type_id"] is None
    assert row["current_neighbourhood_id"] is None


def test_get_place_of_an_unknown_id_returns_no_row(conn):
    assert get_place(conn, -1) is None


def test_lists_return_the_documented_columns(conn, world):
    place_id = make_place(conn, unique("Name"), world["neighbourhood"], world["type"])

    name = db.fetch_one("places/list_names", conn=conn, place_id=place_id)
    address = db.fetch_one("places/list_addresses", conn=conn, place_id=place_id)
    type_row = db.fetch_one("places/list_types", conn=conn, place_id=place_id)
    assert list(name) == ["place_name_id", "name", "is_primary", *PERIOD_COLUMNS]
    assert list(address) == ["place_address_id", "neighbourhood_id", "district", "neighbourhood_name",
                             "latitude", "longitude", "address_text", *PERIOD_COLUMNS]
    assert list(type_row) == ["place_type_assignment_id", "place_type_id", "type_code", "type_name",
                              "type_is_active", *PERIOD_COLUMNS]


def test_history_is_listed_in_timeline_order(conn, world):
    place_id = insert_place(conn, world["contributor"])
    # inserted out of order on purpose
    insert_name(conn, place_id, "unknown period")
    insert_name(conn, place_id, "exact 1990s", exact=("1990-01-01", "2000-01-01"))
    insert_name(conn, place_id, "in use by 1960", start=(None, "1960-12-31"))
    insert_name(conn, place_id, "opened in the 1970s", start=("1970-01-01", "1975-12-31"))
    insert_name(conn, place_id, "exact 1950s", exact=("1950-01-01", "1960-01-01"))

    assert names_of(conn, place_id) == [
        "exact 1950s",          # earliest possible start 1950
        "opened in the 1970s",  # earliest possible start 1970
        "exact 1990s",          # earliest possible start 1990
        "in use by 1960",       # earliest start unknown, latest start known
        "unknown period",       # nothing known
    ]


def test_rows_with_equal_starts_keep_their_entry_order(conn, world):
    place_id = insert_place(conn, world["contributor"])
    first = add_address(conn, place_id, world["neighbourhood"], start=("1970-01-01", "1979-12-31"))
    second = add_address(conn, place_id, world["neighbourhood"], start=("1970-01-01", "1979-12-31"))

    rows = db.fetch_all("places/list_addresses", conn=conn, place_id=place_id)
    assert [r["place_address_id"] for r in rows] == [first, second]


def test_get_row_queries_return_the_row_only_for_its_own_place(conn, world):
    place_id = make_place(conn, unique("Mine"), world["neighbourhood"], world["type"])
    other_id = insert_place(conn, world["contributor"])
    name_id = db.fetch_one("places/list_names", conn=conn, place_id=place_id)["place_name_id"]
    address_id = db.fetch_one("places/list_addresses", conn=conn, place_id=place_id)["place_address_id"]
    type_id = db.fetch_one("places/list_types", conn=conn, place_id=place_id)["place_type_assignment_id"]

    name = db.fetch_one("places/get_name", conn=conn, place_name_id=name_id, place_id=place_id)
    address = db.fetch_one("places/get_address", conn=conn, place_address_id=address_id,
                           place_id=place_id)
    type_row = db.fetch_one("places/get_type", conn=conn, place_type_assignment_id=type_id,
                            place_id=place_id)
    assert list(name) == ["place_name_id", "place_id", "name", "is_primary", *PERIOD_COLUMNS]
    assert list(address) == ["place_address_id", "place_id", "neighbourhood_id", "district",
                             "neighbourhood_name", "latitude", "longitude", "address_text",
                             *PERIOD_COLUMNS]
    assert list(type_row) == ["place_type_assignment_id", "place_id", "place_type_id", "type_code",
                              "type_name", "type_is_active", *PERIOD_COLUMNS]

    assert db.fetch_one("places/get_name", conn=conn, place_name_id=name_id, place_id=other_id) is None
    assert db.fetch_one("places/get_address", conn=conn, place_address_id=address_id,
                        place_id=other_id) is None
    assert db.fetch_one("places/get_type", conn=conn, place_type_assignment_id=type_id,
                        place_id=other_id) is None


# --- overlapping names: where the data is certain -----------------------------

@pytest.fixture
def named_place(conn, world):
    """A place whose exact primary name covers 1970-1990."""
    place_id = insert_place(conn, world["contributor"])
    insert_name(conn, place_id, "Ankara Sineması", exact=("1970-01-01", "1990-01-01"))
    return place_id


def test_exact_primary_name_overlapping_another_is_rejected(conn, named_place):
    with rejected(conn, pg.ExclusionViolation):
        insert_name(conn, named_place, "Yeni Sinema", exact=("1985-01-01", "2000-01-01"))


def test_same_name_as_an_alias_is_accepted(conn, named_place):
    insert_name(conn, named_place, "Yeni Sinema", is_primary=False, exact=("1985-01-01", "2000-01-01"))

    assert "Yeni Sinema" in names_of(conn, named_place)


def test_uncertain_name_that_only_possibly_overlaps_is_accepted(conn, named_place):
    # "renamed sometime in the 1980s, end unknown": possibly in use in 1985,
    # but certain on no day, so it cannot conflict
    insert_name(conn, named_place, "Yeni Sinema", start=("1980-01-01", "1989-12-31"))

    assert "Yeni Sinema" in names_of(conn, named_place)


def test_uncertain_name_certain_inside_another_is_rejected(conn, named_place):
    # opened by 1980 at the latest, closed 1995 at the earliest:
    # certainly in use 1980-1995, which overlaps 1970-1990
    with rejected(conn, pg.ExclusionViolation):
        insert_name(conn, named_place, "Yeni Sinema",
                    start=("1975-01-01", "1980-01-01"), end=("1995-01-01", "1999-12-31"))


def test_adjacent_exact_primary_names_are_accepted(conn, named_place):
    # periods end exclusively, so 1990-01-01 belongs only to the new name
    insert_name(conn, named_place, "Yeni Sinema", exact=("1990-01-01", None))

    assert names_of(conn, named_place) == ["Ankara Sineması", "Yeni Sinema"]


def test_editing_a_name_into_an_overlap_is_rejected(conn, named_place):
    later = insert_name(conn, named_place, "Yeni Sinema", exact=("1990-01-01", None))

    with rejected(conn, pg.ExclusionViolation):
        update_name(conn, later, named_place, "Yeni Sinema", exact=("1989-01-01", None))


def test_overlapping_alias_cannot_be_promoted_to_primary(conn, named_place):
    alias = insert_name(conn, named_place, "Yeni Sinema", is_primary=False,
                        exact=("1985-01-01", None))

    with rejected(conn, pg.ExclusionViolation):
        update_name(conn, alias, named_place, "Yeni Sinema", is_primary=True,
                    exact=("1985-01-01", None))
    # as a primary name it fits once it starts where the other one ends
    assert update_name(conn, alias, named_place, "Yeni Sinema", is_primary=True,
                       exact=("1990-01-01", None)) == {"place_name_id": alias}


def test_overlapping_exact_addresses_are_rejected(conn, world):
    place_id = insert_place(conn, world["contributor"])
    insert_address(conn, place_id, world["neighbourhood"], exact=("1950-01-01", "1980-01-01"))

    with rejected(conn, pg.ExclusionViolation):
        insert_address(conn, place_id, world["neighbourhood"], 39.95, 32.80,
                       exact=("1979-01-01", None))


def test_overlapping_exact_types_are_rejected(conn, world):
    place_id = insert_place(conn, world["contributor"])
    insert_type(conn, place_id, world["type"], exact=("1950-01-01", "1980-01-01"))

    with rejected(conn, pg.ExclusionViolation):
        insert_type(conn, place_id, make_place_type(conn), exact=("1979-01-01", None))


# --- invalid periods ----------------------------------------------------------

INVALID_PERIODS = {
    "start earliest after start latest": {"start": ("1990-01-01", "1980-01-01")},
    "end earliest after end latest": {"end": ("2004-12-31", "2001-01-01")},
    "start after end": {"start": ("2005-01-01", None), "end": (None, "2001-01-01")},
    "still open but with an end window": {"end": ("2001-01-01", None), "ongoing": True},
}


@pytest.mark.parametrize("period_args", INVALID_PERIODS.values(), ids=INVALID_PERIODS.keys())
def test_invalid_uncertain_period_is_rejected(conn, world, period_args):
    place_id = insert_place(conn, world["contributor"])

    with rejected(conn, pg.CheckViolation):
        insert_name(conn, place_id, "Name", **period_args)


def test_exact_period_without_end_that_is_not_still_open_is_rejected(conn, world):
    place_id = insert_place(conn, world["contributor"])
    params = period(exact=("1990-01-01", None)) | {"is_ongoing": False}

    with rejected(conn, pg.CheckViolation):
        db.fetch_one("places/insert_name", conn=conn, place_id=place_id, name="Name",
                     is_primary=True, created_by=None, **params)


def test_exact_period_without_start_is_rejected(conn, world):
    place_id = insert_place(conn, world["contributor"])

    with rejected(conn, pg.CheckViolation):
        insert_type(conn, place_id, world["type"], exact=(None, "1990-01-01"))


def test_invalid_lifetime_is_rejected(conn, world):
    with rejected(conn, pg.CheckViolation):
        insert_place(conn, world["contributor"], start=("1990-01-01", "1980-01-01"))

    place_id = insert_place(conn, world["contributor"])
    with rejected(conn, pg.CheckViolation):
        update_place(conn, place_id, end=("2004-12-31", "2001-01-01"))


@pytest.mark.parametrize("bad_date", ["1990-02-30", "sometime in 1990"])
def test_a_string_that_is_not_a_date_is_a_data_error(conn, world, bad_date):
    place_id = insert_place(conn, world["contributor"])

    with rejected(conn, psycopg.DataError):
        insert_name(conn, place_id, "Name", exact=(bad_date, None))


def test_coordinates_are_checked_by_the_database(conn, world):
    place_id = insert_place(conn, world["contributor"])

    with rejected(conn, pg.CheckViolation):
        insert_address(conn, place_id, world["neighbourhood"], latitude=95, longitude=32.85)
    with rejected(conn, psycopg.DataError):
        insert_address(conn, place_id, world["neighbourhood"], latitude="north", longitude=32.85)


def test_typed_form_values_are_accepted_as_text(conn, world):
    place_id = insert_place(conn, world["contributor"])
    address_id = insert_address(conn, place_id, str(world["neighbourhood"]),
                                latitude="39.9334", longitude="32.8597")
    insert_type(conn, place_id, str(world["type"]))

    row = db.fetch_one("places/get_address", conn=conn, place_address_id=address_id,
                       place_id=place_id)
    assert (row["latitude"], row["longitude"]) == (39.9334, 32.8597)


def test_blank_name_is_rejected(conn, world):
    place_id = insert_place(conn, world["contributor"])

    with rejected(conn, pg.CheckViolation):
        insert_name(conn, place_id, "   ")


# --- a merged place is frozen -------------------------------------------------

def test_merged_place_takes_no_new_name(conn, merged_place):
    source, _ = merged_place

    with rejected(conn, pg.CheckViolation) as caught:
        insert_name(conn, source, "Another name", exact=("2000-01-01", None))
    assert "merged" in str(caught.value)


def test_merged_place_takes_no_new_address(conn, world, merged_place):
    source, _ = merged_place

    with rejected(conn, pg.CheckViolation):
        insert_address(conn, source, world["neighbourhood"], exact=("2000-01-01", None))


def test_merged_place_takes_no_new_type(conn, world, merged_place):
    source, _ = merged_place

    with rejected(conn, pg.CheckViolation):
        insert_type(conn, source, world["type"], exact=("2000-01-01", None))


def test_merged_place_lifetime_and_description_cannot_change(conn, merged_place):
    source, _ = merged_place

    with rejected(conn, pg.CheckViolation):
        update_place(conn, source, "Edited after the merge", exact=("1960-01-01", "1995-01-01"))


def test_merged_place_rows_now_belong_to_the_target(conn, merged_place):
    source, target = merged_place
    moved = db.fetch_all("places/list_names", conn=conn, place_id=target)

    assert db.fetch_all("places/list_names", conn=conn, place_id=source) == []
    for row in moved:
        assert update_name(conn, row["place_name_id"], source, "Renamed",
                           exact=("1960-01-01", "1995-01-01")) is None


# --- editing ------------------------------------------------------------------

def test_update_place_replaces_lifetime_and_description(conn, world):
    place_id = insert_place(conn, world["contributor"], "Old text",
                            start=("1980-01-01", "1989-12-31"))

    assert update_place(conn, place_id, "New text", exact=("1983-05-01", None)) == {"place_id": place_id}
    row = get_place(conn, place_id)
    assert row["description"] == "New text"
    assert row["valid_period"].lower == dt.date(1983, 5, 1)
    assert row["valid_period"].upper is None
    # switching to exact cleared the uncertain bounds
    assert (row["start_earliest"], row["start_latest"]) == (None, None)
    assert row["is_ongoing"] is True


def test_update_name_changes_the_row(conn, world):
    place_id = insert_place(conn, world["contributor"])
    name_id = insert_name(conn, place_id, "Old", exact=("1950-01-01", "1960-01-01"))

    assert update_name(conn, name_id, place_id, "  New  ", is_primary=False,
                       start=("1950-01-01", "1955-12-31")) == {"place_name_id": name_id}
    row = db.fetch_one("places/get_name", conn=conn, place_name_id=name_id, place_id=place_id)
    assert row["name"] == "New"
    assert row["is_primary"] is False
    assert row["valid_period"] is None
    assert row["start_latest"] == dt.date(1955, 12, 31)


def test_update_address_and_type_change_the_row(conn, world):
    place_id = insert_place(conn, world["contributor"])
    address_id = insert_address(conn, place_id, world["neighbourhood"], address_text="Old street")
    type_row_id = insert_type(conn, place_id, world["type"])
    other_nb, other_type = make_neighbourhood(conn), make_place_type(conn)

    assert update_address(conn, address_id, place_id, other_nb, 39.94, 32.87, "",
                          exact=("1960-01-01", None)) == {"place_address_id": address_id}
    assert update_type(conn, type_row_id, place_id, other_type,
                       exact=("1960-01-01", None)) == {"place_type_assignment_id": type_row_id}

    address = db.fetch_one("places/get_address", conn=conn, place_address_id=address_id,
                           place_id=place_id)
    type_row = db.fetch_one("places/get_type", conn=conn, place_type_assignment_id=type_row_id,
                            place_id=place_id)
    assert (address["neighbourhood_id"], address["latitude"], address["address_text"]) == (other_nb, 39.94, None)
    assert type_row["place_type_id"] == other_type


def test_delete_removes_one_row_of_each_history(conn, world):
    place_id = make_place(conn, unique("Name"), world["neighbourhood"], world["type"])
    name_id = add_name(conn, place_id, unique("Alias"), is_primary=False)
    address_id = add_address(conn, place_id, world["neighbourhood"])
    type_row_id = add_type(conn, place_id, world["type"])

    assert db.execute("places/delete_name", conn=conn, place_name_id=name_id, place_id=place_id) == 1
    assert db.execute("places/delete_address", conn=conn, place_address_id=address_id,
                      place_id=place_id) == 1
    assert db.execute("places/delete_type", conn=conn, place_type_assignment_id=type_row_id,
                      place_id=place_id) == 1

    assert len(db.fetch_all("places/list_names", conn=conn, place_id=place_id)) == 1
    assert len(db.fetch_all("places/list_addresses", conn=conn, place_id=place_id)) == 1
    assert len(db.fetch_all("places/list_types", conn=conn, place_id=place_id)) == 1


def test_rows_of_another_place_are_never_touched(conn, world):
    mine = insert_place(conn, world["contributor"])
    theirs = make_place(conn, "Theirs", world["neighbourhood"], world["type"],
                        exact=("1950-01-01", None))
    name_id = db.fetch_one("places/list_names", conn=conn, place_id=theirs)["place_name_id"]
    address_id = db.fetch_one("places/list_addresses", conn=conn, place_id=theirs)["place_address_id"]
    type_row_id = db.fetch_one("places/list_types", conn=conn, place_id=theirs)["place_type_assignment_id"]
    before = [db.fetch_all(f"places/list_{h}", conn=conn, place_id=theirs)
              for h in ("names", "addresses", "types")]

    assert update_name(conn, name_id, mine, "Hijacked", exact=("1950-01-01", None)) is None
    assert update_address(conn, address_id, mine, world["neighbourhood"], 0, 0,
                          exact=("1950-01-01", None)) is None
    assert update_type(conn, type_row_id, mine, make_place_type(conn),
                       exact=("1950-01-01", None)) is None
    assert db.execute("places/delete_name", conn=conn, place_name_id=name_id, place_id=mine) == 0
    assert db.execute("places/delete_address", conn=conn, place_address_id=address_id,
                      place_id=mine) == 0
    assert db.execute("places/delete_type", conn=conn, place_type_assignment_id=type_row_id,
                      place_id=mine) == 0

    after = [db.fetch_all(f"places/list_{h}", conn=conn, place_id=theirs)
             for h in ("names", "addresses", "types")]
    assert after == before


# --- my places ----------------------------------------------------------------

def test_my_places_lists_only_my_places_newest_first(conn, world):
    me, someone_else = world["contributor"], make_user(conn)
    first = make_place(conn, unique("First"), world["neighbourhood"], world["type"], created_by=me)
    second = insert_place(conn, me)
    make_place(conn, unique("Not mine"), world["neighbourhood"], world["type"], created_by=someone_else)

    rows = db.fetch_all("places/list_my_places", conn=conn, user_id=me)
    assert [r["place_id"] for r in rows] == [second, first]
    assert list(rows[0]) == ["place_id", "current_name", "status", "review_status", "created_at",
                             "merged_into_id", "merged_into_name"]
    assert rows[0]["current_name"] is None
    assert rows[1]["review_status"] == "pending"


def test_my_places_says_where_a_merged_place_went(conn, world):
    me = world["contributor"]
    target_name = unique("Kept record")
    target = make_place(conn, target_name, world["neighbourhood"], world["type"],
                        reviewer_id=world["curator"], exact=("1950-01-01", None))
    mine = make_place(conn, unique("My duplicate"), world["neighbourhood"], world["type"],
                      created_by=me, exact=("1960-01-01", "1990-01-01"))
    merge_places(conn, mine, target, world["curator"])

    [row] = db.fetch_all("places/list_my_places", conn=conn, user_id=me)
    assert row["place_id"] == mine
    assert row["status"] == "merged"
    assert row["merged_into_id"] == target
    assert row["current_name"] is None
    assert row["merged_into_name"] == target_name
