"""Query tests for the place timeline page (app/sql/timeline/).

Every test builds its own users, neighbourhoods, types and places, and the
rows are rolled back afterwards.
"""
from __future__ import annotations

import datetime as dt

from app import db
from tests.helpers import (
    add_address,
    add_name,
    add_type,
    make_bare_place,
    make_neighbourhood,
    make_place,
    make_place_type,
    make_user,
    merge_places,
    unique,
)

MISSING_PLACE_ID = -1


# --- calling the queries ------------------------------------------------------

def timeline(conn, place_id) -> list[dict]:
    return db.fetch_all("timeline/place_timeline", conn=conn, place_id=place_id)


def header(conn, place_id) -> dict | None:
    return db.fetch_one("timeline/get_place_header", conn=conn, place_id=place_id)


def resolve(conn, place_id) -> dict | None:
    return db.fetch_one("timeline/resolve_place", conn=conn, place_id=place_id)


def merged_sources(conn, place_id) -> list[dict]:
    return db.fetch_all("timeline/list_merged_sources", conn=conn, place_id=place_id)


def types_held(conn, place_id) -> list[dict]:
    return db.fetch_all("timeline/list_place_types_held", conn=conn, place_id=place_id)


def events(rows) -> list[tuple]:
    return [(row["kind"], row["row_id"]) for row in rows]


# --- place_timeline -----------------------------------------------------------

def test_every_history_row_appears_exactly_once(conn):
    nb_name = unique("Kızılay")
    nb = make_neighbourhood(conn, name=nb_name, district="Çankaya")
    cinema = make_place_type(conn, name="Cinema")
    arcade = make_place_type(conn, name="Shopping arcade")
    place = make_bare_place(conn, exact=("1950-01-01", None))
    first_name = add_name(conn, place, "Büyük Sinema", exact=("1950-01-01", "1970-01-01"))
    second_name = add_name(conn, place, "Yeni Sinema", exact=("1970-01-01", None))
    alias = add_name(conn, place, "Büyük", is_primary=False, ongoing=True)
    old_address = add_address(conn, place, nb, address_text="Atatürk Bulvarı 1",
                              exact=("1950-01-01", "1980-01-01"))
    new_address = add_address(conn, place, nb, latitude=39.93, longitude=32.86,
                              exact=("1980-01-01", None))
    cinema_row = add_type(conn, place, cinema, exact=("1950-01-01", "2005-01-01"))
    arcade_row = add_type(conn, place, arcade, exact=("2005-01-01", None))

    rows = timeline(conn, place)

    assert sorted(events(rows), key=str) == sorted([
        ("lifetime", None),
        ("name", first_name), ("name", second_name), ("name", alias),
        ("address", old_address), ("address", new_address),
        ("type", cinema_row), ("type", arcade_row),
    ], key=str)
    by_event = {(row["kind"], row["row_id"]): row for row in rows}
    assert by_event[("address", old_address)]["label"] == f"Atatürk Bulvarı 1, {nb_name}, Çankaya"
    assert by_event[("address", new_address)]["label"] == f"{nb_name}, Çankaya"
    assert (by_event[("address", new_address)]["latitude"],
            by_event[("address", new_address)]["longitude"]) == (39.93, 32.86)
    assert by_event[("type", arcade_row)]["label"] == "Shopping arcade"
    assert by_event[("name", first_name)]["label"] == "Büyük Sinema"
    assert by_event[("lifetime", None)]["latitude"] is None


def test_alias_is_flagged_and_primary_names_are_not(conn):
    place = make_bare_place(conn)
    primary = add_name(conn, place, "Akün Sineması", exact=("1960-01-01", None))
    alias = add_name(conn, place, "Akün", is_primary=False, exact=("1960-01-01", None))

    detail = {row["row_id"]: row["detail"] for row in timeline(conn, place) if row["kind"] == "name"}

    assert detail == {primary: None, alias: "alias"}


def test_order_with_exact_uncertain_and_unknown_rows(conn):
    nb = make_neighbourhood(conn)
    cinema = make_place_type(conn)
    place = make_bare_place(conn)  # lifetime unknown
    by_1950 = add_name(conn, place, "Known by 1950", is_primary=False, start=(None, "1950-12-31"))
    unknown_name = add_name(conn, place, "Unknown period", is_primary=False)
    early_sixties = add_name(conn, place, "Early sixties", start=("1960-01-01", "1965-12-31"))
    exact_primary = add_name(conn, place, "Exact 1970", exact=("1970-01-01", "1980-01-01"))
    exact_alias = add_name(conn, place, "Exact alias 1970", is_primary=False,
                           exact=("1970-01-01", "1975-01-01"))
    type_row = add_type(conn, place, cinema, exact=("1970-01-01", None))
    address_row = add_address(conn, place, nb, exact=("1970-01-01", None))
    early_seventies = add_name(conn, place, "Early seventies", is_primary=False,
                               start=("1970-01-01", "1972-12-31"))

    rows = timeline(conn, place)

    assert events(rows) == [
        # earliest possible start, earliest first
        ("name", early_sixties),
        # same earliest start (1970-01-01): those that must have started by
        # then first, in the fixed kind order, then by row id
        ("name", exact_primary),
        ("name", exact_alias),
        ("address", address_row),
        ("type", type_row),
        # same earliest start, but may have started as late as 1972
        ("name", early_seventies),
        # earliest start unknown, latest start known
        ("name", by_1950),
        # start entirely unknown: kind order, then row id
        ("lifetime", None),
        ("name", unknown_name),
    ]
    assert rows == timeline(conn, place)

    by_event = {(row["kind"], row["row_id"]): row for row in rows}
    exact = by_event[("name", exact_primary)]
    assert exact["is_exact"] is True
    assert (exact["period_start"], exact["period_end"]) == (dt.date(1970, 1, 1), dt.date(1980, 1, 1))
    uncertain = by_event[("name", early_sixties)]
    assert uncertain["is_exact"] is False
    assert (uncertain["period_start"], uncertain["period_end"]) == (dt.date(1960, 1, 1), None)
    assert (uncertain["start_earliest"], uncertain["start_latest"]) == (
        dt.date(1960, 1, 1), dt.date(1965, 12, 31))
    open_ended = by_event[("type", type_row)]
    assert (open_ended["period_start"], open_ended["period_end"]) == (dt.date(1970, 1, 1), None)
    assert open_ended["is_ongoing"] is True
    unknown = by_event[("name", unknown_name)]
    assert (unknown["period_start"], unknown["period_end"], unknown["is_exact"]) == (None, None, False)


def test_lifetime_row_is_present_when_the_lifetime_is_unknown(conn):
    place = make_bare_place(conn)

    rows = timeline(conn, place)

    assert len(rows) == 1
    lifetime = rows[0]
    assert lifetime["kind"] == "lifetime"
    assert lifetime["row_id"] is None
    assert lifetime["label"] == "Lifetime of the place"
    assert lifetime["is_exact"] is False
    assert (lifetime["period_start"], lifetime["period_end"]) == (None, None)
    assert lifetime["valid_period"] is None
    assert lifetime["start_earliest"] is None and lifetime["end_latest"] is None


def test_timeline_of_an_unknown_id_is_empty(conn):
    assert timeline(conn, MISSING_PLACE_ID) == []


# --- resolve_place --------------------------------------------------------------

def test_a_merged_id_resolves_to_its_target(conn):
    curator = make_user(conn, "curator")
    nb = make_neighbourhood(conn)
    cinema = make_place_type(conn)
    source = make_place(conn, unique("Source"), nb, cinema)
    target = make_place(conn, unique("Target"), nb, cinema)
    merge_places(conn, source, target, curator)

    assert resolve(conn, source) == {"place_id": source, "resolved_place_id": target, "was_merged": True}
    assert resolve(conn, target) == {"place_id": target, "resolved_place_id": target, "was_merged": False}


def test_an_id_merged_twice_resolves_to_the_final_target(conn):
    curator = make_user(conn, "curator")
    nb = make_neighbourhood(conn)
    cinema = make_place_type(conn)
    first = make_place(conn, unique("First"), nb, cinema)
    middle = make_place(conn, unique("Middle"), nb, cinema)
    final = make_place(conn, unique("Final"), nb, cinema)
    merge_places(conn, first, middle, curator)
    merge_places(conn, middle, final, curator)

    assert resolve(conn, first)["resolved_place_id"] == final
    assert resolve(conn, middle)["resolved_place_id"] == final


def test_an_unknown_id_does_not_resolve(conn):
    assert resolve(conn, MISSING_PLACE_ID) is None


# --- get_place_header -----------------------------------------------------------

def test_header_shows_current_values_and_lifetime(conn):
    owner = make_user(conn)
    nb_name = unique("Ulus")
    nb = make_neighbourhood(conn, name=nb_name, district="Altındağ")
    cinema = make_place_type(conn, name="Cinema")
    arcade = make_place_type(conn, name="Shopping arcade")
    place = make_bare_place(conn, created_by=owner, description="A cinema on the square.",
                            start=("1948-01-01", "1952-12-31"), ongoing=True)
    add_name(conn, place, "Old Name", exact=("1950-01-01", "1990-01-01"))
    add_name(conn, place, "New Name", exact=("1990-01-01", None))
    add_address(conn, place, nb, latitude=39.94, longitude=32.85, address_text="Meydan 3",
                exact=("1950-01-01", None))
    add_type(conn, place, cinema, exact=("1950-01-01", "2000-01-01"))
    add_type(conn, place, arcade, exact=("2000-01-01", None))

    row = header(conn, place)

    assert row["place_id"] == place
    assert (row["status"], row["review_status"]) == ("active", "pending")
    assert row["description"] == "A cinema on the square."
    assert row["created_by"] == owner
    assert row["created_by_username"] is not None
    assert row["current_name"] == "New Name"
    assert (row["current_place_type_id"], row["current_type_name"]) == (arcade, "Shopping arcade")
    assert row["current_address_text"] == "Meydan 3"
    assert (row["current_neighbourhood_id"], row["current_neighbourhood_name"],
            row["current_district"]) == (nb, nb_name, "Altındağ")
    assert (row["current_latitude"], row["current_longitude"]) == (39.94, 32.85)
    assert (row["start_earliest"], row["start_latest"]) == (dt.date(1948, 1, 1), dt.date(1952, 12, 31))
    assert row["valid_period"] is None
    assert row["is_ongoing"] is True
    assert (row["merged_into_id"], row["merged_into_name"]) == (None, None)


def test_header_of_a_merged_place_names_its_target(conn):
    curator = make_user(conn, "curator")
    nb = make_neighbourhood(conn)
    cinema = make_place_type(conn)
    target_name = unique("Target")
    source = make_place(conn, unique("Source"), nb, cinema)
    target = make_place(conn, target_name, nb, cinema)
    merge_places(conn, source, target, curator)

    row = header(conn, source)

    assert row["status"] == "merged"
    assert (row["merged_into_id"], row["merged_into_name"]) == (target, target_name)
    assert row["current_name"] is None


def test_an_unknown_id_gives_no_header_row(conn):
    assert header(conn, MISSING_PLACE_ID) is None


# --- list_merged_sources --------------------------------------------------------

def test_a_merge_target_lists_its_sources_with_their_old_names(conn):
    curator = make_user(conn, "curator", username=unique("curator"))
    nb = make_neighbourhood(conn)
    cinema = make_place_type(conn)
    target = make_place(conn, "Ankara Sineması", nb, cinema, exact=("1950-01-01", None))
    source = make_bare_place(conn)
    add_name(conn, source, "Eski Sinema", exact=("1940-01-01", "1950-01-01"))
    add_name(conn, source, "Ankara Sinemasi", exact=("1950-01-01", None))
    add_name(conn, source, "Sinema", is_primary=False, ongoing=True)
    merge_id = merge_places(conn, source, target, curator, note="Same building.")

    rows = merged_sources(conn, target)

    assert len(rows) == 1
    row = rows[0]
    assert row["merge_id"] == merge_id
    assert row["source_place_id"] == source
    assert row["source_name"] == "Ankara Sinemasi"
    assert row["merge_target_id"] == target
    assert row["merged_by"] == curator
    assert row["merged_by_username"] is not None
    assert row["note"] == "Same building."
    assert row["merged_at"] is not None


def test_sources_of_an_earlier_merge_are_listed_on_the_final_target(conn):
    curator = make_user(conn, "curator")
    nb = make_neighbourhood(conn)
    cinema = make_place_type(conn)
    first_name, middle_name = unique("First"), unique("Middle")
    first = make_place(conn, first_name, nb, cinema)
    middle = make_place(conn, middle_name, nb, cinema)
    final = make_place(conn, unique("Final"), nb, cinema)
    merge_places(conn, first, middle, curator)
    merge_places(conn, middle, final, curator)

    rows = merged_sources(conn, final)

    assert [(r["source_place_id"], r["source_name"], r["merge_target_id"]) for r in rows] == [
        (first, first_name, middle),
        (middle, middle_name, final),
    ]
    assert merged_sources(conn, middle) == []


def test_a_place_with_nothing_merged_into_it_lists_no_sources(conn):
    assert merged_sources(conn, make_bare_place(conn)) == []


# --- list_place_types_held ------------------------------------------------------

def test_types_held_are_distinct_with_the_current_one_first(conn):
    cinema = make_place_type(conn, name="Cinema")
    shop = make_place_type(conn, name="Shop")
    arcade = make_place_type(conn, name="Shopping arcade")
    place = make_bare_place(conn)
    add_type(conn, place, cinema, exact=("1950-01-01", "1980-01-01"))
    add_type(conn, place, shop, exact=("1980-01-01", "1990-01-01"))
    add_type(conn, place, cinema, exact=("1990-01-01", "2000-01-01"))
    add_type(conn, place, arcade, exact=("2000-01-01", None))

    rows = types_held(conn, place)

    assert [(r["place_type_id"], r["name"], r["is_current"]) for r in rows] == [
        (arcade, "Shopping arcade", True),
        (cinema, "Cinema", False),
        (shop, "Shop", False),
    ]
    assert all(r["code"] for r in rows)


def test_a_place_without_types_holds_none(conn):
    assert types_held(conn, make_bare_place(conn)) == []
