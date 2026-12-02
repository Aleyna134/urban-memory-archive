"""Query tests for the live reports (app/sql/reports/).

Every test builds its own neighbourhood, types, places and submissions, so the
seed data cannot change the counts; the test transaction is rolled back
afterwards. The global reports (most remembered, no verified source) are
checked on the test's own places within the full result.

Years for the trend are derived from the database's current year in
Europe/Istanbul, with the same expression the query uses, so the data stays
inside the 20-year window whenever the tests run.
"""
from __future__ import annotations

import datetime as dt

import pytest

from app import db
from tests.helpers import (add_address, add_name, add_type, make_bare_place, make_neighbourhood,
                           make_place, make_place_type, make_submission, make_user,
                           merge_places, review_place, unique)


def day(year, month=1, d=1) -> str:
    return dt.date(year, month, d).isoformat()


@pytest.fixture
def this_year(conn) -> int:
    return conn.execute(
        "SELECT extract(year FROM now() AT TIME ZONE 'Europe/Istanbul')::int AS year"
    ).fetchone()["year"]


@pytest.fixture
def curator(conn) -> int:
    return make_user(conn, "curator")


@pytest.fixture
def neighbourhood(conn) -> int:
    return make_neighbourhood(conn, name=unique("Kızılay"), district="Çankaya")


# --- type_trend -------------------------------------------------------------------

def trend(conn, neighbourhood_id) -> list[dict]:
    return db.fetch_all("reports/type_trend", conn=conn, neighbourhood_id=neighbourhood_id)


def counts_by_year(rows, place_type_id) -> dict[int, tuple[int, int]]:
    """{year: (confirmed_count, possible_count)} for one type."""
    return {r["year"]: (r["confirmed_count"], r["possible_count"])
            for r in rows if r["place_type_id"] == place_type_id}


def expected(first, last, rule) -> dict[int, tuple[int, int]]:
    return {year: rule(year) for year in range(first, last + 1)}


def test_type_trend_counts_confirmed_and_possible_places_per_year(conn, this_year, curator,
                                                                  neighbourhood):
    y = this_year
    cinema = make_place_type(conn, name=unique("Cinema"))
    # Exact lifetime that ended on 1 January of y-5: last counted in y-6.
    make_place(conn, unique("Closed Sinema"), neighbourhood, cinema, reviewer_id=curator,
               exact=(day(y - 25), day(y - 5)))
    # Opened sometime between y-15 and the last day of y-13, still open:
    # possible in y-15 and y-14, confirmed from y-13 on.
    make_place(conn, unique("Vague Sinema"), neighbourhood, cinema, reviewer_id=curator,
               start=(day(y - 15), day(y - 13, 12, 31)), ongoing=True)
    # Lifetime and type certain, but the address here only possibly from y-12
    # and certainly from the middle of y-10: possible in y-12 and y-11.
    moved_in = make_bare_place(conn, exact=(day(y - 30), None))
    add_name(conn, moved_in, unique("Moved-in Sinema"), exact=(day(y - 30), None))
    add_type(conn, moved_in, cinema, exact=(day(y - 30), None))
    add_address(conn, moved_in, neighbourhood, start=(day(y - 12), day(y - 10, 6, 30)), ongoing=True)
    review_place(conn, moved_in, curator)

    def rule(year):
        confirmed = (year <= y - 6) + (year >= y - 13) + (year >= y - 10)
        possible = (y - 15 <= year <= y - 14) + (y - 12 <= year <= y - 11)
        return confirmed, possible

    rows = trend(conn, neighbourhood)
    assert counts_by_year(rows, cinema) == expected(y - 19, y, rule)
    assert {r["place_type_id"] for r in rows} == {cinema}


def test_type_trend_counts_a_changed_type_under_both_in_the_year_of_change(conn, this_year, curator,
                                                                          neighbourhood):
    y = this_year
    cinema = make_place_type(conn, name=unique("Cinema"))
    arcade = make_place_type(conn, name=unique("Arcade"))
    place = make_bare_place(conn, exact=(day(y - 30), None))
    add_name(conn, place, unique("Renkli Sinema"), exact=(day(y - 30), None))
    add_address(conn, place, neighbourhood, exact=(day(y - 30), None))
    add_type(conn, place, cinema, exact=(day(y - 30), day(y - 10, 7, 1)))
    add_type(conn, place, arcade, exact=(day(y - 10, 7, 1), None))
    review_place(conn, place, curator)

    rows = trend(conn, neighbourhood)
    assert counts_by_year(rows, cinema) == expected(y - 19, y, lambda yr: (int(yr <= y - 10), 0))
    assert counts_by_year(rows, arcade) == expected(y - 19, y, lambda yr: (int(yr >= y - 10), 0))


def test_type_trend_change_and_label_follow_first_and_last_year(conn, this_year, curator,
                                                               neighbourhood):
    y = this_year
    cinema = make_place_type(conn, name=unique("Cinema"))
    arcade = make_place_type(conn, name=unique("Arcade"))
    cafe = make_place_type(conn, name=unique("Cafe"))
    # Two cinemas at the start; one closes, the other becomes an arcade.
    make_place(conn, unique("Closed Sinema"), neighbourhood, cinema, reviewer_id=curator,
               exact=(day(y - 30), day(y - 4)))
    converted = make_bare_place(conn, exact=(day(y - 30), None))
    add_name(conn, converted, unique("Converted Sinema"), exact=(day(y - 30), None))
    add_address(conn, converted, neighbourhood, exact=(day(y - 30), None))
    add_type(conn, converted, cinema, exact=(day(y - 30), day(y - 10, 7, 1)))
    add_type(conn, converted, arcade, exact=(day(y - 10, 7, 1), None))
    review_place(conn, converted, curator)
    # A cafe that was there all along.
    make_place(conn, unique("Steady Kahvesi"), neighbourhood, cafe, reviewer_id=curator,
               exact=(day(y - 30), None))

    # The summary columns are repeated, unchanged, on all 20 rows of a type.
    summary: dict[int, set] = {}
    for r in trend(conn, neighbourhood):
        summary.setdefault(r["place_type_id"], set()).add(
            (r["first_year_total"], r["last_year_total"], r["change"], r["trend"]))
    assert summary[cinema] == {(2, 0, -2, "declined")}
    assert summary[arcade] == {(0, 1, 1, "grew")}
    assert summary[cafe] == {(1, 1, 0, "unchanged")}


def test_type_trend_has_every_year_for_every_type_with_zeros(conn, this_year, curator, neighbourhood):
    y = this_year
    cinema = make_place_type(conn, name=unique("Cinema"))
    bakery = make_place_type(conn, name=unique("Bakery"))
    gone = make_place_type(conn, name=unique("Gone"))
    # Only in the middle of the window.
    make_place(conn, unique("Short-lived Sinema"), neighbourhood, cinema, reviewer_id=curator,
               exact=(day(y - 12), day(y - 7)))
    make_place(conn, unique("Fırın"), neighbourhood, bakery, reviewer_id=curator,
               exact=(day(y - 3), None))
    # Closed before the window starts: its type is not listed at all.
    make_place(conn, unique("Old Place"), neighbourhood, gone, reviewer_id=curator,
               exact=(day(y - 40), day(y - 20)))

    rows = trend(conn, neighbourhood)
    assert {r["place_type_id"] for r in rows} == {cinema, bakery}
    for place_type in (cinema, bakery):
        assert [r["year"] for r in rows if r["place_type_id"] == place_type] == list(range(y - 19, y + 1))
    assert counts_by_year(rows, cinema) == expected(y - 19, y, lambda yr: (int(y - 12 <= yr <= y - 8), 0))
    assert [r for r in rows if r["place_type_id"] == cinema][0]["trend"] == "unchanged"
    assert rows == sorted(rows, key=lambda r: (r["place_type"], r["place_type_id"], r["year"]))


def test_type_trend_moved_place_stops_counting_in_the_old_neighbourhood(conn, this_year, curator,
                                                                       neighbourhood):
    y = this_year
    other = make_neighbourhood(conn, name=unique("Ulus"), district="Altındağ")
    shop = make_place_type(conn, name=unique("Record shop"))
    place = make_bare_place(conn, exact=(day(y - 30), None))
    add_name(conn, place, unique("Plakçı"), exact=(day(y - 30), None))
    add_type(conn, place, shop, exact=(day(y - 30), None))
    add_address(conn, place, neighbourhood, exact=(day(y - 30), day(y - 8, 4, 1)))
    add_address(conn, place, other, latitude=39.94, longitude=32.86, exact=(day(y - 8, 4, 1), None))
    review_place(conn, place, curator)

    old_rows = trend(conn, neighbourhood)
    assert counts_by_year(old_rows, shop) == expected(y - 19, y, lambda yr: (int(yr <= y - 8), 0))
    assert old_rows[-1]["trend"] == "declined"
    new_rows = trend(conn, other)
    assert counts_by_year(new_rows, shop) == expected(y - 19, y, lambda yr: (int(yr >= y - 8), 0))


def test_type_trend_counts_a_place_once_per_type_and_year(conn, this_year, curator, neighbourhood):
    y = this_year
    cinema = make_place_type(conn, name=unique("Cinema"))
    place = make_bare_place(conn, exact=(day(y - 30), None))
    add_name(conn, place, unique("Yeni Sinema"), exact=(day(y - 30), None))
    # Two cinema rows meeting in y-12 and two addresses in the same
    # neighbourhood meeting in y-8: both boundary years match two rows.
    add_type(conn, place, cinema, exact=(day(y - 30), day(y - 12, 5, 1)))
    add_type(conn, place, cinema, exact=(day(y - 12, 5, 1), None))
    add_address(conn, place, neighbourhood, exact=(day(y - 30), day(y - 8, 9, 1)))
    add_address(conn, place, neighbourhood, latitude=39.93, exact=(day(y - 8, 9, 1), None))
    review_place(conn, place, curator)

    assert counts_by_year(trend(conn, neighbourhood), cinema) == expected(y - 19, y, lambda yr: (1, 0))


def test_type_trend_ignores_pending_rejected_and_merged_places(conn, this_year, curator, neighbourhood):
    y = this_year
    cinema = make_place_type(conn, name=unique("Cinema"))
    lifetime = {"exact": (day(y - 30), None)}
    target = make_place(conn, unique("Büyük Sinema"), neighbourhood, cinema, reviewer_id=curator,
                        **lifetime)
    duplicate = make_place(conn, unique("Buyuk Sinema"), neighbourhood, cinema, reviewer_id=curator,
                           **lifetime)
    make_place(conn, unique("Pending Sinema"), neighbourhood, cinema, **lifetime)
    rejected_place = make_place(conn, unique("Rejected Sinema"), neighbourhood, cinema, **lifetime)
    review_place(conn, rejected_place, curator, decision="rejected")

    assert counts_by_year(trend(conn, neighbourhood), cinema)[y] == (2, 0)
    merge_places(conn, duplicate, target, curator)
    assert counts_by_year(trend(conn, neighbourhood), cinema) == expected(y - 19, y, lambda yr: (1, 0))


def test_type_trend_of_an_empty_neighbourhood_has_no_rows(conn):
    assert trend(conn, make_neighbourhood(conn)) == []


# --- most_remembered ----------------------------------------------------------------

@pytest.fixture
def archive(conn, curator, neighbourhood):
    return {
        "curator": curator,
        "contributor": make_user(conn),
        "neighbourhood": neighbourhood,
        "place_type": make_place_type(conn, name=unique("Cinema")),
    }


def approved_place(conn, archive, name_prefix="Sinema", **period_args) -> int:
    period_args = period_args or {"exact": ("1960-01-01", "1995-01-01")}
    return make_place(conn, unique(name_prefix), archive["neighbourhood"], archive["place_type"],
                      reviewer_id=archive["curator"], **period_args)


def submit(conn, archive, place_ids, kind="memory", decision="approved") -> int:
    """A submission linked to the places; decision None leaves it pending."""
    return make_submission(conn, archive["contributor"], place_ids=place_ids, kind=kind,
                           reviewer_id=archive["curator"] if decision else None,
                           decision=decision or "approved")


def remembered(conn, limit=None) -> list[dict]:
    return db.fetch_all("reports/most_remembered", conn=conn, limit=limit)


def remembered_by_id(conn) -> dict[int, dict]:
    return {r["place_id"]: r for r in remembered(conn)}


def test_most_remembered_breaks_the_count_down_by_kind(conn, archive):
    place = approved_place(conn, archive)
    for kind in ("memory", "memory", "oral_account", "photo", "document", "newspaper_clipping"):
        submit(conn, archive, [place], kind=kind)

    row = remembered_by_id(conn)[place]
    assert row["submission_count"] == 6
    assert (row["memory_count"], row["oral_account_count"], row["photo_count"],
            row["document_count"], row["newspaper_clipping_count"]) == (2, 1, 1, 1, 1)
    neighbourhood = conn.execute(
        "SELECT name, district FROM neighbourhood WHERE neighbourhood_id = %s",
        (archive["neighbourhood"],)).fetchone()
    assert (row["neighbourhood"], row["district"]) == (neighbourhood["name"], neighbourhood["district"])
    assert row["place_type"].startswith("Cinema")
    assert row["name"].startswith("Sinema")


def test_most_remembered_counts_only_approved_submissions(conn, archive):
    place = approved_place(conn, archive)
    submit(conn, archive, [place], kind="memory")
    submit(conn, archive, [place], kind="photo", decision=None)
    submit(conn, archive, [place], kind="document", decision="rejected")
    only_pending = approved_place(conn, archive)
    submit(conn, archive, [only_pending], kind="memory", decision=None)

    rows = remembered_by_id(conn)
    assert rows[place]["submission_count"] == 1
    assert (rows[place]["memory_count"], rows[place]["photo_count"], rows[place]["document_count"]) \
        == (1, 0, 0)
    assert only_pending not in rows


def test_most_remembered_counts_a_shared_submission_for_each_place(conn, archive):
    first = approved_place(conn, archive)
    second = approved_place(conn, archive)
    submit(conn, archive, [first, second], kind="newspaper_clipping")
    submit(conn, archive, [first], kind="memory")

    rows = remembered_by_id(conn)
    assert rows[first]["submission_count"] == 2
    assert rows[second]["submission_count"] == 1
    assert rows[second]["newspaper_clipping_count"] == 1


def test_most_remembered_lists_public_places_only(conn, archive):
    pending_place = make_place(conn, unique("Pending"), archive["neighbourhood"],
                               archive["place_type"], exact=("1960-01-01", "1995-01-01"))
    submit(conn, archive, [pending_place])
    target = approved_place(conn, archive)
    source = approved_place(conn, archive)
    submit(conn, archive, [target])
    submit(conn, archive, [source], kind="photo")
    merge_places(conn, source, target, archive["curator"])

    rows = remembered_by_id(conn)
    assert pending_place not in rows
    assert source not in rows
    assert (rows[target]["submission_count"], rows[target]["photo_count"]) == (2, 1)


def test_most_remembered_orders_by_count_then_name_and_applies_the_limit(conn, archive):
    most = approved_place(conn, archive, "Zeytin")
    tied_b = approved_place(conn, archive, "Beta")
    tied_a = approved_place(conn, archive, "Alfa")
    for place, count in ((most, 3), (tied_b, 2), (tied_a, 2)):
        for _ in range(count):
            submit(conn, archive, [place])

    rows = remembered(conn)
    ours = [r["place_id"] for r in rows if r["place_id"] in (most, tied_a, tied_b)]
    assert ours == [most, tied_a, tied_b]
    counts = [r["submission_count"] for r in rows]
    assert counts == sorted(counts, reverse=True)
    assert remembered(conn, limit=2) == rows[:2]


# --- places_without_verified_source --------------------------------------------------

def unverified(conn) -> dict[int, dict]:
    return {r["place_id"]: r for r in db.fetch_all("reports/places_without_verified_source", conn=conn)}


def test_place_with_only_an_approved_memory_is_listed(conn, archive):
    place = approved_place(conn, archive)
    submit(conn, archive, [place], kind="memory")
    submit(conn, archive, [place], kind="oral_account")

    row = unverified(conn)[place]
    assert row["approved_submission_count"] == 2


@pytest.mark.parametrize("kind", ["photo", "document", "newspaper_clipping"])
def test_place_with_an_approved_source_is_not_listed(conn, archive, kind):
    place = approved_place(conn, archive)
    submit(conn, archive, [place], kind="memory")
    submit(conn, archive, [place], kind=kind)

    assert place not in unverified(conn)


def test_place_whose_sources_are_pending_or_rejected_is_listed(conn, archive):
    pending_document = approved_place(conn, archive)
    submit(conn, archive, [pending_document], kind="document", decision=None)
    rejected_photo = approved_place(conn, archive)
    submit(conn, archive, [rejected_photo], kind="photo", decision="rejected")
    nothing = approved_place(conn, archive)

    rows = unverified(conn)
    for place in (pending_document, rejected_photo, nothing):
        assert rows[place]["approved_submission_count"] == 0


def test_places_without_verified_source_are_public_and_carry_their_lifetime(conn, archive):
    exact = approved_place(conn, archive, "Alfa", exact=("1960-03-01", "1995-01-01"))
    uncertain = approved_place(conn, archive, "Beta", start=("1980-01-01", "1989-12-31"),
                               end=("2001-01-01", "2004-12-31"))
    pending_place = make_place(conn, unique("Pending"), archive["neighbourhood"],
                               archive["place_type"], exact=("1960-01-01", "1995-01-01"))

    rows = unverified(conn)
    assert pending_place not in rows
    assert (rows[exact]["valid_period"].lower, rows[exact]["valid_period"].upper) \
        == (dt.date(1960, 3, 1), dt.date(1995, 1, 1))
    assert rows[exact]["is_ongoing"] is False
    assert rows[uncertain]["valid_period"] is None
    assert (rows[uncertain]["start_earliest"], rows[uncertain]["start_latest"],
            rows[uncertain]["end_earliest"], rows[uncertain]["end_latest"]) \
        == (dt.date(1980, 1, 1), dt.date(1989, 12, 31), dt.date(2001, 1, 1), dt.date(2004, 12, 31))
    assert [p for p in rows if p in (exact, uncertain)] == [exact, uncertain]
