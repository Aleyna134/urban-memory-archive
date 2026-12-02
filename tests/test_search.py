"""Query tests for place search (app/sql/search/search_places.sql).

Other public places (seed data) may exist in the database, so every test looks
only at the places it created: by id, or by filtering on a neighbourhood or a
type that exists only inside the test.
"""
from __future__ import annotations

import pytest

from app import db
from tests.helpers import (add_address, add_name, add_type, make_bare_place, make_neighbourhood,
                           make_place_type, make_user, review_place)

SEARCH_COLUMNS = [
    "place_id", "name", "matched_name", "similarity",
    "place_type_id", "place_type", "neighbourhood_id", "district", "neighbourhood",
    "certainty",
    "valid_period", "start_earliest", "start_latest", "end_earliest", "end_latest", "is_ongoing",
]


def search(conn, name=None, place_type_id=None, neighbourhood_id=None, year=None, limit=None):
    return db.fetch_all("search/search_places", conn=conn, name=name, place_type_id=place_type_id,
                        neighbourhood_id=neighbourhood_id, year=year, limit=limit)


def rows_for(rows, *place_ids) -> list[dict]:
    """The result rows about the given places, in result order."""
    return [row for row in rows if row["place_id"] in place_ids]


def found_ids(rows, *place_ids) -> set[int]:
    return {row["place_id"] for row in rows_for(rows, *place_ids)}


@pytest.fixture
def world(conn):
    """A curator, a neighbourhood and a place type that exist only in this test."""
    return {
        "curator": make_user(conn, role="curator"),
        "neighbourhood": make_neighbourhood(conn, district="Çankaya"),
        "place_type": make_place_type(conn, name="Cinema"),
    }


def public_place(conn, world, names, approved=True, neighbourhood_id=None, place_type_id=None,
                 **lifetime) -> int:
    """A place with one address and one type over its lifetime and the given names.

    names: list of (name, is_primary, period keyword arguments).
    """
    place_id = make_bare_place(conn, **lifetime)
    for name, is_primary, name_period in names:
        add_name(conn, place_id, name, is_primary=is_primary, **name_period)
    add_address(conn, place_id, neighbourhood_id or world["neighbourhood"], **lifetime)
    add_type(conn, place_id, place_type_id or world["place_type"], **lifetime)
    if approved:
        review_place(conn, place_id, world["curator"])
    return place_id


def simple_place(conn, world, name, **kwargs) -> int:
    lifetime = {key: kwargs.pop(key) for key in ("exact", "start", "end", "ongoing") if key in kwargs}
    return public_place(conn, world, [(name, True, lifetime)], **kwargs, **lifetime)


# --- result shape --------------------------------------------------------------

def test_result_columns_and_values_without_filters(conn, world):
    place_id = simple_place(conn, world, "Akün Sineması", exact=("1953-01-01", "1999-06-01"))

    rows = search(conn, neighbourhood_id=world["neighbourhood"])

    assert list(rows[0]) == SEARCH_COLUMNS
    row = rows_for(rows, place_id)[0]
    assert row["name"] == "Akün Sineması"
    assert row["matched_name"] is None
    assert row["similarity"] is None
    assert row["certainty"] is None
    assert row["place_type_id"] == world["place_type"]
    assert row["place_type"] == "Cinema"
    assert row["neighbourhood_id"] == world["neighbourhood"]
    assert row["district"] == "Çankaya"
    assert str(row["valid_period"]) == "[1953-01-01, 1999-06-01)"
    assert row["is_ongoing"] is False


# --- name matching -------------------------------------------------------------

def test_finds_a_place_by_its_former_name(conn, world):
    place_id = public_place(conn, world, [
        ("Kervansaray Pasajı", True, {"exact": ("1958-01-01", "1976-01-01")}),
        ("Zafer Çarşısı", True, {"exact": ("1976-01-01", None)}),
    ], exact=("1958-01-01", None))

    rows = rows_for(search(conn, name="Kervansaray Pasajı"), place_id)

    assert len(rows) == 1
    assert rows[0]["name"] == "Zafer Çarşısı"
    assert rows[0]["matched_name"] == "Kervansaray Pasajı"
    assert float(rows[0]["similarity"]) == 1.0


def test_finds_a_place_by_a_misspelled_name(conn, world):
    place_id = simple_place(conn, world, "Büyük Sinema", exact=("1948-01-01", "1990-01-01"))

    rows = rows_for(search(conn, name="Büyk Sinema"), place_id)

    assert len(rows) == 1
    assert rows[0]["name"] == "Büyük Sinema"
    assert rows[0]["matched_name"] is None
    assert 0.6 <= float(rows[0]["similarity"]) < 1.0


def test_finds_a_place_by_an_alias(conn, world):
    place_id = public_place(conn, world, [
        ("Gençlik Parkı", True, {"exact": ("1943-01-01", None)}),
        ("Lunapark", False, {"exact": ("1950-01-01", None)}),
    ], exact=("1943-01-01", None))

    rows = rows_for(search(conn, name="lunapark"), place_id)

    assert len(rows) == 1
    assert rows[0]["name"] == "Gençlik Parkı"
    assert rows[0]["matched_name"] == "Lunapark"


def test_plain_substring_inside_a_word_matches_in_any_case(conn, world):
    # 'NEMA' is part of one word, so its trigram score is low; the substring test finds it.
    place_id = simple_place(conn, world, "Ulus Sineması", exact=("1950-01-01", "1995-01-01"))

    rows = rows_for(search(conn, name="NEMA"), place_id)

    assert len(rows) == 1
    assert float(rows[0]["similarity"]) < 0.6


@pytest.mark.parametrize("typed, stored", [
    ("KIZILAY", "Kızılay Sineması"),
    ("kizilay", "Kızılay Sineması"),
    ("isik", "Işık Pastanesi"),
    ("IŞIK", "Işık Pastanesi"),
    ("ışık", "Işık Pastanesi"),
    ("inci", "İnci Pastanesi"),
    ("buyuk sinema", "Büyük Sinema"),
    ("cigdem", "Çiğdem Lokantası"),
    ("ÇİĞDEM", "Çiğdem Lokantası"),
])
def test_turkish_letters_match_in_any_case_and_without_their_marks(conn, world, typed, stored):
    place_id = simple_place(conn, world, stored, exact=("1960-01-01", None))

    rows = rows_for(search(conn, name=typed), place_id)

    assert len(rows) == 1
    assert rows[0]["name"] == stored            # shown as stored, not folded
    assert rows[0]["matched_name"] is None
    assert float(rows[0]["similarity"]) == 1.0


def test_wildcards_in_the_search_text_are_literal(conn, world):
    place_id = simple_place(conn, world, "Piknik", exact=("1960-01-01", "2002-01-01"))

    assert found_ids(search(conn, name="%"), place_id) == set()
    assert found_ids(search(conn, name="P_knik"), place_id) == set()


def test_unrelated_text_finds_nothing(conn, world):
    place_id = simple_place(conn, world, "Ankara Palas", exact=("1928-01-01", None))

    assert found_ids(search(conn, name="Gazino"), place_id) == set()


def test_one_row_per_place_when_several_names_match(conn, world):
    place_id = public_place(conn, world, [
        ("Ankara Sineması", True, {"exact": ("1950-01-01", "1970-01-01")}),
        ("Yeni Ankara Sineması", True, {"exact": ("1970-01-01", None)}),
        ("Ankara Sinema Salonu", False, {}),
    ], exact=("1950-01-01", None))

    rows = rows_for(search(conn, name="Ankara Sineması"), place_id)

    assert len(rows) == 1
    # The former name and the current name both score 1; on a tie the current
    # name wins, so no other name is reported as the match.
    assert rows[0]["name"] == "Yeni Ankara Sineması"
    assert rows[0]["matched_name"] is None
    assert float(rows[0]["similarity"]) == 1.0


def test_equally_good_former_names_report_the_one_entered_first(conn, world):
    # Both former names fold to the same key and score 1.
    place_id = make_bare_place(conn, exact=("1950-01-01", None))
    first = add_name(conn, place_id, "Kervan Sineması", exact=("1950-01-01", "1960-01-01"))
    add_name(conn, place_id, "Kervan Sinemasi", exact=("1960-01-01", "1970-01-01"))
    add_name(conn, place_id, "Yıldız Pasajı", exact=("1970-01-01", None))
    add_address(conn, place_id, world["neighbourhood"], exact=("1950-01-01", None))
    add_type(conn, place_id, world["place_type"], exact=("1950-01-01", None))
    review_place(conn, place_id, world["curator"])

    def matched():
        return [row["matched_name"] for row in rows_for(search(conn, name="kervan sinemasi"),
                                                         place_id)]

    assert matched() == ["Kervan Sineması"]
    # An update writes a new row version, so the first name now lies after the
    # second one in the table; the result must not follow that order.
    conn.execute("UPDATE place_name SET name = name WHERE place_name_id = %s", (first,))
    assert matched() == ["Kervan Sineması"]


def test_ranked_by_similarity_then_name(conn, world):
    exact_hit = simple_place(conn, world, "Yeni Sinema", exact=("1960-01-01", "1990-01-01"))
    longer = simple_place(conn, world, "Çiftlik Sineması", exact=("1960-01-01", "1990-01-01"))
    tie_a = simple_place(conn, world, "Alemdar Sinema", exact=("1960-01-01", "1990-01-01"))

    rows = rows_for(search(conn, name="sinema", neighbourhood_id=world["neighbourhood"]),
                    exact_hit, longer, tie_a)

    # 'Alemdar Sinema' and 'Yeni Sinema' both score 1 and are ordered by name.
    assert [row["place_id"] for row in rows] == [tie_a, exact_hit, longer]
    assert [float(row["similarity"]) for row in rows][0:2] == [1.0, 1.0]
    assert float(rows[2]["similarity"]) < 1.0


# --- which places are searchable ------------------------------------------------

def test_pending_and_rejected_places_are_absent(conn, world):
    pending = simple_place(conn, world, "Bekleyen Sinema", approved=False,
                           exact=("1960-01-01", "1980-01-01"))
    rejected_place = simple_place(conn, world, "Reddedilen Sinema", approved=False,
                                  exact=("1960-01-01", "1980-01-01"))
    review_place(conn, rejected_place, world["curator"], decision="rejected")

    assert found_ids(search(conn, name="Sinema"), pending, rejected_place) == set()
    assert found_ids(search(conn), pending, rejected_place) == set()


def test_merged_place_is_absent_and_its_name_leads_to_the_target(conn, world):
    target = simple_place(conn, world, "Kızılay Emek İş Hanı", exact=("1965-01-01", None))
    source = simple_place(conn, world, "Emek Pasajı", exact=("1965-01-01", None))
    conn.execute("SELECT merge_places(%s, %s, %s)", (source, target, world["curator"]))

    rows = search(conn, name="Emek Pasajı")

    assert found_ids(rows, source) == set()
    target_row = rows_for(rows, target)[0]
    assert target_row["name"] == "Kızılay Emek İş Hanı"
    assert target_row["matched_name"] == "Emek Pasajı"
    assert found_ids(search(conn, neighbourhood_id=world["neighbourhood"]), source, target) == {target}


# --- year filter ---------------------------------------------------------------

def test_year_filter_boundaries_of_an_exact_lifetime(conn, world):
    place_id = simple_place(conn, world, "Sus Pastanesi", exact=("1970-06-01", "1985-06-01"))

    def certainty_in(year):
        rows = rows_for(search(conn, year=year, neighbourhood_id=world["neighbourhood"]), place_id)
        return rows[0]["certainty"] if rows else None

    assert certainty_in(1969) is None
    assert certainty_in(1970) == "confirmed"      # opening year
    assert certainty_in(1985) == "confirmed"      # closing year
    assert certainty_in(1986) is None             # year after closing


def test_year_filter_treats_the_end_of_a_period_as_exclusive(conn, world):
    place_id = simple_place(conn, world, "Kutlu Lokantası", exact=("1970-01-01", "1985-01-01"))

    assert found_ids(search(conn, year=1984, neighbourhood_id=world["neighbourhood"]), place_id) \
        == {place_id}
    assert found_ids(search(conn, year=1985, neighbourhood_id=world["neighbourhood"]), place_id) \
        == set()


def test_uncertain_place_is_possible_in_its_windows_and_confirmed_between_them(conn, world):
    place_id = simple_place(conn, world, "Yeni Gazino",
                            start=("1960-01-01", "1964-12-31"), end=("1990-01-01", "1994-12-31"))

    def certainty_in(year):
        rows = rows_for(search(conn, year=year, neighbourhood_id=world["neighbourhood"]), place_id)
        return rows[0]["certainty"] if rows else None

    assert certainty_in(1959) is None
    assert certainty_in(1962) == "possible"
    assert certainty_in(1975) == "confirmed"
    assert certainty_in(1992) == "possible"
    assert certainty_in(1995) is None

    row = rows_for(search(conn, year=1962, neighbourhood_id=world["neighbourhood"]), place_id)[0]
    assert row["valid_period"] is None
    assert str(row["start_earliest"]) == "1960-01-01"
    assert str(row["end_latest"]) == "1994-12-31"


def test_place_with_unknown_lifetime_is_possible_in_any_year(conn, world):
    place_id = simple_place(conn, world, "Eski Han")

    rows = rows_for(search(conn, year=1900, neighbourhood_id=world["neighbourhood"]), place_id)

    assert rows[0]["certainty"] == "possible"


# --- type and neighbourhood filters --------------------------------------------

def test_type_filter_uses_the_type_history_and_the_year(conn, world):
    arcade = make_place_type(conn, name="Shopping arcade")
    cinema = world["place_type"]
    place_id = make_bare_place(conn, exact=("1960-01-01", None))
    add_name(conn, place_id, "Kavaklıdere Sineması", exact=("1960-01-01", None))
    add_address(conn, place_id, world["neighbourhood"], exact=("1960-01-01", None))
    add_type(conn, place_id, cinema, exact=("1960-01-01", "1995-01-01"))
    add_type(conn, place_id, arcade, exact=("1995-01-01", None))
    review_place(conn, place_id, world["curator"])

    assert found_ids(search(conn, place_type_id=cinema), place_id) == {place_id}
    assert found_ids(search(conn, place_type_id=arcade), place_id) == {place_id}
    assert found_ids(search(conn, place_type_id=cinema, year=1980), place_id) == {place_id}
    assert found_ids(search(conn, place_type_id=cinema, year=2000), place_id) == set()
    assert found_ids(search(conn, place_type_id=arcade, year=1980), place_id) == set()

    row = rows_for(search(conn, place_type_id=cinema, year=1980), place_id)[0]
    assert row["place_type_id"] == arcade        # the displayed type is the current one
    assert row["place_type"] == "Shopping arcade"


def test_neighbourhood_filter_uses_the_address_history_and_the_year(conn, world):
    old_quarter = make_neighbourhood(conn, district="Altındağ")
    new_quarter = world["neighbourhood"]
    place_id = make_bare_place(conn, exact=("1950-01-01", None))
    add_name(conn, place_id, "Ulus Kitabevi", exact=("1950-01-01", None))
    add_address(conn, place_id, old_quarter, exact=("1950-01-01", "1980-01-01"))
    add_address(conn, place_id, new_quarter, exact=("1980-01-01", None))
    add_type(conn, place_id, world["place_type"], exact=("1950-01-01", None))
    review_place(conn, place_id, world["curator"])

    assert found_ids(search(conn, neighbourhood_id=old_quarter), place_id) == {place_id}
    assert found_ids(search(conn, neighbourhood_id=old_quarter, year=1970), place_id) == {place_id}
    assert found_ids(search(conn, neighbourhood_id=old_quarter, year=1990), place_id) == set()
    assert found_ids(search(conn, neighbourhood_id=new_quarter, year=1970), place_id) == set()

    row = rows_for(search(conn, neighbourhood_id=old_quarter), place_id)[0]
    assert row["neighbourhood_id"] == new_quarter
    assert row["district"] == "Çankaya"


def test_all_filters_combined(conn, world):
    other_type = make_place_type(conn, name="Bookshop")
    other_quarter = make_neighbourhood(conn)
    wanted = simple_place(conn, world, "Bulvar Sineması", exact=("1960-01-01", "1990-01-01"))
    wrong_year = simple_place(conn, world, "Bulvar Sineması", exact=("1991-01-01", "1999-01-01"))
    wrong_type = simple_place(conn, world, "Bulvar Sineması", place_type_id=other_type,
                              exact=("1960-01-01", "1990-01-01"))
    wrong_quarter = simple_place(conn, world, "Bulvar Sineması", neighbourhood_id=other_quarter,
                                 exact=("1960-01-01", "1990-01-01"))
    wrong_name = simple_place(conn, world, "Kızılırmak Oteli", exact=("1960-01-01", "1990-01-01"))
    candidates = (wanted, wrong_year, wrong_type, wrong_quarter, wrong_name)

    rows = search(conn, name="bulvar sineması", place_type_id=world["place_type"],
                  neighbourhood_id=world["neighbourhood"], year=1975)

    assert found_ids(rows, *candidates) == {wanted}
    row = rows_for(rows, wanted)[0]
    assert row["certainty"] == "confirmed"
    assert float(row["similarity"]) == 1.0


def test_each_filter_alone_narrows_the_result(conn, world):
    other_type = make_place_type(conn, name="Bookshop")
    other_quarter = make_neighbourhood(conn)
    a = simple_place(conn, world, "Tunalı Kitabevi", place_type_id=other_type,
                     exact=("1960-01-01", "1970-01-01"))
    b = simple_place(conn, world, "Dost Kitabevi", neighbourhood_id=other_quarter,
                     exact=("1980-01-01", "1990-01-01"))

    assert found_ids(search(conn, name="Tunalı Kitabevi"), a, b) == {a}
    assert found_ids(search(conn, place_type_id=other_type), a, b) == {a}
    assert found_ids(search(conn, neighbourhood_id=other_quarter), a, b) == {b}
    assert found_ids(search(conn, year=1985), a, b) == {b}


# --- no filters and limit ------------------------------------------------------

def test_no_filters_returns_every_public_place_ordered_by_name(conn, world):
    zeta = simple_place(conn, world, "Zeta Pastanesi", exact=("1970-01-01", None))
    alfa = simple_place(conn, world, "Alfa Pastanesi", exact=("1970-01-01", None))
    pending = simple_place(conn, world, "Beta Pastanesi", approved=False, exact=("1970-01-01", None))

    rows = rows_for(search(conn), zeta, alfa, pending)

    assert [row["place_id"] for row in rows] == [alfa, zeta]


def test_limit_bounds_the_number_of_rows(conn, world):
    ids = [simple_place(conn, world, name, exact=("1970-01-01", None))
           for name in ("Kafe Üç", "Kafe Bir", "Kafe İki")]

    rows = search(conn, neighbourhood_id=world["neighbourhood"], limit=2)

    assert len(rows) == 2
    assert {row["place_id"] for row in rows} <= set(ids)
    assert len(search(conn, limit=1)) == 1
