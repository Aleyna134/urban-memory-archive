"""Query tests for the map view (app/sql/map/).

Every test builds its own places and the rows are rolled back afterwards. Other
public places may exist in the database, so assertions look only at the rows
of the places a test created.
"""
from __future__ import annotations

import datetime as dt

import pytest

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
    review_place,
    unique,
)


# --- calling the queries ------------------------------------------------------

def on_map(conn, year, place_type_id=None) -> dict[int, dict]:
    """The map's rows for a year, keyed by place_id; fails if a place appears twice."""
    rows = db.fetch_all("map/map_places", conn=conn, year=year, place_type_id=place_type_id)
    place_ids = [row["place_id"] for row in rows]
    assert len(place_ids) == len(set(place_ids)), "a place appears more than once"
    return {row["place_id"]: row for row in rows}


def year_range(conn) -> dict:
    return db.fetch_one("map/year_range", conn=conn)


@pytest.fixture
def curator(conn) -> int:
    return make_user(conn, role="curator")


@pytest.fixture
def neighbourhood(conn) -> int:
    return make_neighbourhood(conn)


@pytest.fixture
def cinema(conn) -> int:
    return make_place_type(conn, name="Cinema")


def make_public_place(conn, curator, neighbourhood, place_type_id, **period_args) -> int:
    """An approved place whose name, address and type share its lifetime."""
    return make_place(conn, unique("Place"), neighbourhood, place_type_id,
                      reviewer_id=curator, **period_args)


# --- result shape ---------------------------------------------------------------

def test_row_carries_name_address_type_and_certainty(conn, curator, cinema):
    kizilay = make_neighbourhood(conn, name=unique("Kızılay"), district="Çankaya")
    place_id = make_bare_place(conn, exact=("1960-01-01", "1990-01-01"))
    add_name(conn, place_id, "Büyük Sinema", exact=("1960-01-01", "1990-01-01"))
    add_address(conn, place_id, kizilay, 39.9208, 32.8541, address_text="Atatürk Bulvarı",
                exact=("1960-01-01", "1990-01-01"))
    add_type(conn, place_id, cinema, exact=("1960-01-01", "1990-01-01"))
    review_place(conn, place_id, curator)

    row = on_map(conn, 1975)[place_id]

    assert row["name"] == "Büyük Sinema"
    assert (row["latitude"], row["longitude"]) == (39.9208, 32.8541)
    assert row["address_text"] == "Atatürk Bulvarı"
    assert row["district"] == "Çankaya"
    assert row["neighbourhood"].startswith("Kızılay")
    assert row["place_type_id"] == cinema
    assert row["place_type"] == "Cinema"
    assert row["certainty"] == "confirmed"


# --- values valid in the year -------------------------------------------------

def test_moved_place_shows_the_address_of_the_year(conn, curator, cinema):
    old_quarter = make_neighbourhood(conn, name=unique("Ulus"), district="Altındağ")
    new_quarter = make_neighbourhood(conn, name=unique("Kızılay"), district="Çankaya")
    place_id = make_bare_place(conn, exact=("1950-01-01", "2010-01-01"))
    add_name(conn, place_id, unique("Moved"), exact=("1950-01-01", "2010-01-01"))
    add_type(conn, place_id, cinema, exact=("1950-01-01", "2010-01-01"))
    add_address(conn, place_id, old_quarter, 39.9410, 32.8540, address_text="Old street",
                exact=("1950-01-01", "1980-01-01"))
    add_address(conn, place_id, new_quarter, 39.9200, 32.8540, address_text="New street",
                exact=("1980-01-01", "2010-01-01"))
    review_place(conn, place_id, curator)

    early = on_map(conn, 1965)[place_id]
    late = on_map(conn, 1995)[place_id]

    assert (early["latitude"], early["address_text"], early["district"]) == \
        (39.9410, "Old street", "Altındağ")
    assert (late["latitude"], late["address_text"], late["district"]) == \
        (39.9200, "New street", "Çankaya")


def test_renamed_place_shows_the_name_of_the_year(conn, curator, neighbourhood, cinema):
    place_id = make_bare_place(conn, exact=("1950-01-01", "2010-01-01"))
    add_name(conn, place_id, "Old name", exact=("1950-01-01", "1975-06-01"))
    add_name(conn, place_id, "New name", exact=("1975-06-01", "2010-01-01"))
    add_address(conn, place_id, neighbourhood, exact=("1950-01-01", "2010-01-01"))
    add_type(conn, place_id, cinema, exact=("1950-01-01", "2010-01-01"))
    review_place(conn, place_id, curator)

    assert on_map(conn, 1960)[place_id]["name"] == "Old name"
    assert on_map(conn, 1990)[place_id]["name"] == "New name"


def test_year_of_a_rename_and_a_move_gives_one_row_with_the_newer_values(
        conn, curator, neighbourhood, cinema):
    place_id = make_bare_place(conn, exact=("1950-01-01", "2010-01-01"))
    add_name(conn, place_id, "Old name", exact=("1950-01-01", "1975-06-01"))
    add_name(conn, place_id, "New name", exact=("1975-06-01", "2010-01-01"))
    add_address(conn, place_id, neighbourhood, 39.90, 32.85, exact=("1950-01-01", "1975-03-01"))
    add_address(conn, place_id, neighbourhood, 39.95, 32.85, exact=("1975-03-01", "2010-01-01"))
    add_type(conn, place_id, cinema, exact=("1950-01-01", "2010-01-01"))
    review_place(conn, place_id, curator)

    row = on_map(conn, 1975)[place_id]

    assert row["name"] == "New name"
    assert row["latitude"] == 39.95


def test_certain_row_wins_over_a_newer_row_that_only_possibly_held(
        conn, curator, neighbourhood, cinema):
    place_id = make_bare_place(conn, exact=("1950-01-01", None))
    add_name(conn, place_id, unique("Place"), exact=("1950-01-01", None))
    add_type(conn, place_id, cinema, exact=("1950-01-01", None))
    add_address(conn, place_id, neighbourhood, 39.90, 32.85, exact=("1950-01-01", "1980-01-01"))
    # moved sometime between 1975 and 1985 and still there; certain only from 1985
    add_address(conn, place_id, neighbourhood, 39.95, 32.85,
                start=("1975-01-01", "1985-01-01"), ongoing=True)
    review_place(conn, place_id, curator)

    assert on_map(conn, 1978)[place_id]["latitude"] == 39.90
    assert on_map(conn, 1982)[place_id]["latitude"] == 39.95


def test_a_primary_name_of_the_year_wins_over_an_alias(conn, curator, neighbourhood, cinema):
    place_id = make_bare_place(conn, exact=("1950-01-01", None))
    add_name(conn, place_id, "Nickname", is_primary=False, exact=("1950-01-01", None))
    # given sometime between 1960 and 1975 and still in use
    add_name(conn, place_id, "Primary name", start=("1960-01-01", "1975-01-01"), ongoing=True)
    add_address(conn, place_id, neighbourhood, exact=("1950-01-01", None))
    add_type(conn, place_id, cinema, exact=("1950-01-01", None))
    review_place(conn, place_id, curator)

    # 1955: no primary name yet, the alias is the name of the year
    assert on_map(conn, 1955)[place_id]["name"] == "Nickname"
    # 1965: the primary name only possibly held, but it still wins over the alias
    assert on_map(conn, 1965)[place_id]["name"] == "Primary name"
    assert on_map(conn, 1990)[place_id]["name"] == "Primary name"


def test_an_alias_of_the_year_is_shown_when_no_primary_name_covers_it(
        conn, curator, neighbourhood, cinema):
    place_id = make_bare_place(conn, exact=("1950-01-01", None))
    add_name(conn, place_id, "Today's name", exact=("1990-01-01", None))
    add_name(conn, place_id, "Name of the fifties", is_primary=False,
             exact=("1950-01-01", "1990-01-01"))
    add_address(conn, place_id, neighbourhood, exact=("1950-01-01", None))
    add_type(conn, place_id, cinema, exact=("1950-01-01", None))
    review_place(conn, place_id, curator)

    assert on_map(conn, 1960)[place_id]["name"] == "Name of the fifties"
    assert on_map(conn, 1995)[place_id]["name"] == "Today's name"


def test_after_a_merge_the_demoted_name_of_the_source_is_shown_for_its_years(
        conn, curator, neighbourhood, cinema):
    # The target existed from 1950, but its name is known only from 1965. The
    # source's name conflicts with it from 1965 and is demoted to an alias;
    # before 1965 the source's name is the only one the place had.
    target = make_bare_place(conn, exact=("1950-01-01", None))
    add_name(conn, target, "Target name", exact=("1965-01-01", None))
    add_address(conn, target, neighbourhood, exact=("1950-01-01", None))
    add_type(conn, target, cinema, exact=("1950-01-01", None))
    review_place(conn, target, curator)
    source = make_place(conn, "Source name", neighbourhood, cinema,
                        exact=("1950-01-01", "1980-01-01"))
    merge_places(conn, source, target, curator)
    demoted = conn.execute(
        "SELECT is_primary FROM place_name WHERE place_id = %s AND name = 'Source name'",
        (target,),
    ).fetchone()

    assert demoted["is_primary"] is False
    assert on_map(conn, 1955)[target]["name"] == "Source name"
    assert on_map(conn, 1970)[target]["name"] == "Target name"


def test_falls_back_to_the_current_values_when_no_history_row_overlaps_the_year(
        conn, curator, cinema):
    arcade = make_place_type(conn, name="Shopping arcade")
    old_quarter = make_neighbourhood(conn, district="Altındağ")
    new_quarter = make_neighbourhood(conn, district="Çankaya")
    # the lifetime starts in 1950, but the history is only known from 2000
    place_id = make_bare_place(conn, exact=("1950-01-01", "2020-01-01"))
    add_name(conn, place_id, "Middle name", exact=("2000-01-01", "2010-01-01"))
    add_name(conn, place_id, "Latest name", exact=("2010-01-01", "2020-01-01"))
    add_address(conn, place_id, old_quarter, 39.90, 32.85, exact=("2000-01-01", "2010-01-01"))
    add_address(conn, place_id, new_quarter, 39.95, 32.86, exact=("2010-01-01", "2020-01-01"))
    add_type(conn, place_id, cinema, exact=("2000-01-01", "2010-01-01"))
    add_type(conn, place_id, arcade, exact=("2010-01-01", "2020-01-01"))
    review_place(conn, place_id, curator)
    current = conn.execute(
        "SELECT name, latitude, longitude, place_type_id FROM place_current WHERE place_id = %s",
        (place_id,),
    ).fetchone()

    row = on_map(conn, 1960)[place_id]

    assert current["name"] == "Latest name"
    assert (row["name"], row["latitude"], row["longitude"], row["place_type_id"]) == \
        (current["name"], current["latitude"], current["longitude"], current["place_type_id"])
    assert row["district"] == "Çankaya"


# --- certainty and year boundaries --------------------------------------------

def test_uncertain_place_is_possible_in_its_windows_and_confirmed_between(
        conn, curator, neighbourhood, cinema):
    # opened sometime in 1960-1964, closed sometime in 1990-1994
    place_id = make_public_place(conn, curator, neighbourhood, cinema,
                                 start=("1960-01-01", "1965-01-01"),
                                 end=("1990-01-01", "1995-01-01"))

    def certainty(year):
        row = on_map(conn, year).get(place_id)
        return row and row["certainty"]

    assert certainty(1959) is None
    assert certainty(1960) == "possible"
    assert certainty(1964) == "possible"
    assert certainty(1965) == "confirmed"
    assert certainty(1989) == "confirmed"
    assert certainty(1990) == "possible"
    assert certainty(1994) == "possible"
    assert certainty(1995) is None


def test_exact_place_from_opening_year_to_closing_year(conn, curator, neighbourhood, cinema):
    place_id = make_public_place(conn, curator, neighbourhood, cinema,
                                 exact=("1970-03-15", "1985-06-01"))

    assert place_id not in on_map(conn, 1969)
    assert on_map(conn, 1970)[place_id]["certainty"] == "confirmed"
    assert on_map(conn, 1985)[place_id]["certainty"] == "confirmed"
    assert place_id not in on_map(conn, 1986)


def test_place_closed_on_the_first_of_january_is_gone_that_year(
        conn, curator, neighbourhood, cinema):
    place_id = make_public_place(conn, curator, neighbourhood, cinema,
                                 exact=("1970-01-01", "1985-01-01"))

    assert on_map(conn, 1984)[place_id]["certainty"] == "confirmed"
    assert place_id not in on_map(conn, 1985)


def test_place_with_unknown_lifetime_is_possible_in_any_year(conn, curator, neighbourhood, cinema):
    place_id = make_public_place(conn, curator, neighbourhood, cinema)

    assert on_map(conn, 1900)[place_id]["certainty"] == "possible"
    assert on_map(conn, 2020)[place_id]["certainty"] == "possible"


# --- which places are on the map ----------------------------------------------

def test_pending_rejected_and_merged_places_are_absent(conn, curator, neighbourhood, cinema):
    lifetime = {"exact": ("1960-01-01", "2000-01-01")}
    pending = make_place(conn, unique("Pending"), neighbourhood, cinema, **lifetime)
    rejected_place = make_place(conn, unique("Rejected"), neighbourhood, cinema, **lifetime)
    review_place(conn, rejected_place, curator, decision="rejected")
    source = make_public_place(conn, curator, neighbourhood, cinema, **lifetime)
    target = make_public_place(conn, curator, neighbourhood, cinema, **lifetime)
    merge_places(conn, source, target, curator)

    rows = on_map(conn, 1980)

    assert pending not in rows
    assert rejected_place not in rows
    assert source not in rows
    assert target in rows


def test_place_without_any_address_is_left_out(conn, curator, cinema):
    place_id = make_bare_place(conn, exact=("1960-01-01", "2000-01-01"))
    add_name(conn, place_id, unique("Nowhere"), exact=("1960-01-01", "2000-01-01"))
    add_type(conn, place_id, cinema, exact=("1960-01-01", "2000-01-01"))
    review_place(conn, place_id, curator)

    assert place_id not in on_map(conn, 1980)


def test_type_filter_uses_the_type_of_the_year(conn, curator, neighbourhood, cinema):
    arcade = make_place_type(conn, name="Shopping arcade")
    place_id = make_bare_place(conn, exact=("1950-01-01", None))
    add_name(conn, place_id, unique("Cinema then arcade"), exact=("1950-01-01", None))
    add_address(conn, place_id, neighbourhood, exact=("1950-01-01", None))
    add_type(conn, place_id, cinema, exact=("1950-01-01", "2000-01-01"))
    add_type(conn, place_id, arcade, exact=("2000-01-01", None))
    review_place(conn, place_id, curator)

    assert on_map(conn, 1990)[place_id]["place_type"] == "Cinema"
    assert place_id in on_map(conn, 1990, place_type_id=cinema)
    assert place_id not in on_map(conn, 1990, place_type_id=arcade)

    assert on_map(conn, 2010)[place_id]["place_type"] == "Shopping arcade"
    assert place_id not in on_map(conn, 2010, place_type_id=cinema)
    assert place_id in on_map(conn, 2010, place_type_id=arcade)


def test_type_filter_in_the_year_of_a_type_change_finds_both_types(
        conn, curator, neighbourhood, cinema):
    arcade = make_place_type(conn, name="Shopping arcade")
    place_id = make_bare_place(conn, exact=("1950-01-01", None))
    add_name(conn, place_id, unique("Cinema then arcade"), exact=("1950-01-01", None))
    add_address(conn, place_id, neighbourhood, exact=("1950-01-01", None))
    add_type(conn, place_id, cinema, exact=("1950-01-01", "2010-06-01"))
    add_type(conn, place_id, arcade, exact=("2010-06-01", None))
    review_place(conn, place_id, curator)

    unfiltered = on_map(conn, 2010)[place_id]
    as_cinema = on_map(conn, 2010, place_type_id=cinema)[place_id]
    as_arcade = on_map(conn, 2010, place_type_id=arcade)[place_id]

    assert (unfiltered["place_type_id"], unfiltered["place_type"]) == (arcade, "Shopping arcade")
    assert (as_cinema["place_type_id"], as_cinema["place_type"]) == (cinema, "Cinema")
    assert (as_arcade["place_type_id"], as_arcade["place_type"]) == (arcade, "Shopping arcade")


def test_type_filter_ignores_the_current_type_in_a_year_without_type_rows(
        conn, curator, neighbourhood, cinema):
    arcade = make_place_type(conn, name="Shopping arcade")
    # the lifetime starts in 1950, but the types are only known from 2000
    place_id = make_bare_place(conn, exact=("1950-01-01", None))
    add_name(conn, place_id, unique("Sparse history"), exact=("1950-01-01", None))
    add_address(conn, place_id, neighbourhood, exact=("1950-01-01", None))
    add_type(conn, place_id, cinema, exact=("2000-01-01", "2010-01-01"))
    add_type(conn, place_id, arcade, exact=("2010-01-01", None))
    review_place(conn, place_id, curator)

    assert on_map(conn, 1960)[place_id]["place_type_id"] == arcade
    assert place_id not in on_map(conn, 1960, place_type_id=arcade)
    assert place_id not in on_map(conn, 1960, place_type_id=cinema)


# --- year range ---------------------------------------------------------------

def test_year_range_starts_at_the_earliest_public_lifetime(conn, curator, neighbourhood, cinema):
    make_public_place(conn, curator, neighbourhood, cinema, exact=("1700-05-01", "1750-01-01"))
    # an unknown start says nothing about how early the slider should go
    make_public_place(conn, curator, neighbourhood, cinema, start=(None, "1650-01-01"), ongoing=True)
    # pending places do not count
    make_place(conn, unique("Pending"), neighbourhood, cinema, exact=("1500-01-01", "1600-01-01"))

    assert year_range(conn)["min_year"] == 1700


def test_year_range_ends_at_the_last_year_a_public_place_may_have_existed(
        conn, curator, neighbourhood, cinema):
    # end exclusive: closing on 1 January 3001 means the last year is 3000
    make_public_place(conn, curator, neighbourhood, cinema, exact=("2990-01-01", "3001-01-01"))

    assert year_range(conn)["max_year"] == 3000


def test_year_range_open_lifetime_reaches_the_current_year(conn, curator, neighbourhood, cinema):
    make_public_place(conn, curator, neighbourhood, cinema, exact=("1700-01-01", None))

    assert year_range(conn) == {"min_year": 1700, "max_year": dt.date.today().year}


def test_year_range_without_public_places_is_the_current_year(conn):
    # An empty temporary table named place hides the real one for the rest of
    # this rolled-back transaction, because temporary tables come first in the
    # search path.
    conn.execute("CREATE TEMPORARY TABLE place (LIKE place INCLUDING GENERATED)")

    this_year = dt.date.today().year
    assert year_range(conn) == {"min_year": this_year, "max_year": this_year}
