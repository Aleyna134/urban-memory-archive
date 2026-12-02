"""Query tests for merging duplicate places (app/sql/merge/).

The rules of merge_places itself are tested in db/tests/schema_test.sql; these
tests check the application's queries around it: calling the merge, the
history list, the detail page and the per-row outcome. Each test builds its own
places; the test transaction is rolled back afterwards.
"""
from __future__ import annotations

import datetime as dt

import psycopg.errors as pg
import pytest
from psycopg.types.range import Range

from app import db
from tests.helpers import (add_address, add_name, add_type, make_bare_place, make_neighbourhood,
                           make_place, make_place_type, make_user, rejected, review_place, unique)


@pytest.fixture
def world(conn):
    return {
        "curator": make_user(conn, "curator", username=unique("curator")),
        "contributor": make_user(conn),
        "neighbourhood": make_neighbourhood(conn, name=unique("Ulus"), district="Altındağ"),
        "place_type": make_place_type(conn, name=unique("Restaurant")),
    }


def merge(conn, source, target, actor, note=None) -> int:
    return db.fetch_one("merge/merge_places", conn=conn, source_id=source, target_id=target,
                        actor_id=actor, note=note)["merge_id"]


def state_of(conn, place_id) -> dict:
    """Everything a merge could change about one place."""
    def rows(table, key):
        return conn.execute(f"SELECT * FROM {table} WHERE place_id = %s ORDER BY {key}",
                            (place_id,)).fetchall()
    return {
        "place": conn.execute("SELECT * FROM place WHERE place_id = %s", (place_id,)).fetchone(),
        "names": rows("place_name", "place_name_id"),
        "addresses": rows("place_address", "place_address_id"),
        "types": rows("place_type_assignment", "place_type_assignment_id"),
    }


def daterange(lower, upper) -> Range:
    """The daterange [lower, upper) as psycopg returns it; None = unbounded."""
    return Range(*(None if d is None else dt.date.fromisoformat(d) for d in (lower, upper)), "[)")


# --- merge_places ----------------------------------------------------------------------

def test_merge_returns_the_merge_and_retires_the_source(conn, world):
    target = make_place(conn, "Ankara Palas Lokantası", world["neighbourhood"], world["place_type"],
                        reviewer_id=world["curator"])
    source = make_place(conn, "Ankara Palas Lokantasi", world["neighbourhood"], world["place_type"])

    merge_id = merge(conn, source, target, world["curator"], note="same restaurant")

    assert isinstance(merge_id, int)
    row = conn.execute("SELECT status, merged_into_id FROM place WHERE place_id = %s",
                       (source,)).fetchone()
    assert (row["status"], row["merged_into_id"]) == ("merged", target)


def test_a_failed_merge_leaves_both_places_untouched(conn, world):
    # An approved place may only be merged into an approved one.
    source = make_place(conn, "Gençlik Lokantası", world["neighbourhood"], world["place_type"],
                        reviewer_id=world["curator"], exact=("1960-01-01", "1990-01-01"))
    add_name(conn, source, "Gençlik", is_primary=False)
    target = make_place(conn, "Genclik Lokantasi", world["neighbourhood"], world["place_type"],
                        exact=("1965-01-01", None))
    before = (state_of(conn, source), state_of(conn, target))

    with rejected(conn, pg.CheckViolation):
        merge(conn, source, target, world["curator"])

    assert (state_of(conn, source), state_of(conn, target)) == before
    assert conn.execute("SELECT count(*) AS n FROM place_merge WHERE source_place_id = %s",
                        (source,)).fetchone()["n"] == 0


def test_a_contributor_cannot_merge(conn, world):
    target = make_place(conn, "Çiftlik Lokantası", world["neighbourhood"], world["place_type"],
                        reviewer_id=world["curator"])
    source = make_place(conn, "Ciftlik Lokantasi", world["neighbourhood"], world["place_type"])
    before = (state_of(conn, source), state_of(conn, target))

    with rejected(conn, pg.InsufficientPrivilege):
        merge(conn, source, target, world["contributor"])

    assert (state_of(conn, source), state_of(conn, target)) == before


# --- list_merges and get_merge -----------------------------------------------------------

def test_merge_history_shows_the_source_under_its_old_name(conn, world):
    # Overlapping exact periods: the source's name conflicts with the target's
    # and becomes an alias, so the target keeps its own current name.
    target = make_place(conn, "Kale Lokantası", world["neighbourhood"], world["place_type"],
                        reviewer_id=world["curator"], exact=("1960-01-01", None))
    source = make_place(conn, "Kale Lokantasi", world["neighbourhood"], world["place_type"],
                        exact=("1965-01-01", None))
    merge_id = merge(conn, source, target, world["curator"], note="entered twice")

    rows = db.fetch_all("merge/list_merges", conn=conn, limit=None)
    [row] = [r for r in rows if r["merge_id"] == merge_id]

    assert row["source_place_id"] == source
    assert row["source_name"] == "Kale Lokantasi"
    assert row["target_place_id"] == target
    assert row["target_name"] == "Kale Lokantası"
    assert row["target_merged_into_id"] is None
    assert row["merged_by"] == world["curator"]
    assert row["merged_by_username"].startswith("curator")
    assert row["note"] == "entered twice"


def test_merge_history_is_newest_first_and_limited(conn, world):
    target = make_place(conn, "Kale Lokantası", world["neighbourhood"], world["place_type"],
                        reviewer_id=world["curator"])
    first = merge(conn, make_place(conn, "Kale Lokanta", world["neighbourhood"], world["place_type"]),
                  target, world["curator"])
    second = merge(conn, make_place(conn, "Kale Lok.", world["neighbourhood"], world["place_type"]),
                   target, world["curator"])

    rows = db.fetch_all("merge/list_merges", conn=conn, limit=2)

    # Both merges share now() inside the test transaction; the id breaks the tie.
    assert [r["merge_id"] for r in rows] == [second, first]


def test_merge_history_follows_a_target_merged_later(conn, world):
    final = make_place(conn, "Sakarya Lokantası", world["neighbourhood"], world["place_type"],
                       reviewer_id=world["curator"])
    middle = make_place(conn, "Sakarya Lokantasi", world["neighbourhood"], world["place_type"])
    source = make_place(conn, "Sakarya Lok.", world["neighbourhood"], world["place_type"])
    merge_id = merge(conn, source, middle, world["curator"])
    merge(conn, middle, final, world["curator"])

    row = db.fetch_one("merge/get_merge", conn=conn, merge_id=merge_id)

    assert row["target_place_id"] == middle
    assert row["target_name"] is None
    assert row["target_merged_into_id"] == final
    assert row["source_name"] == "Sakarya Lok."


def test_get_merge_returns_the_snapshot(conn, world):
    target = make_place(conn, "Kale Lokantası", world["neighbourhood"], world["place_type"],
                        reviewer_id=world["curator"])
    source = make_place(conn, "Kale Lokantasi", world["neighbourhood"], world["place_type"])
    conn.execute("UPDATE place SET description = 'Pending duplicate' WHERE place_id = %s", (source,))
    add_name(conn, source, "Kale", is_primary=False)
    merge_id = merge(conn, source, target, world["curator"])

    row = db.fetch_one("merge/get_merge", conn=conn, merge_id=merge_id)

    assert row["merge_id"] == merge_id
    assert row["source_name"] == "Kale Lokantasi"
    snapshot = row["source_snapshot"]
    assert isinstance(snapshot, dict)
    assert snapshot["place"]["place_id"] == source
    assert snapshot["place"]["description"] == "Pending duplicate"
    assert sorted(n["name"] for n in snapshot["names"]) == ["Kale", "Kale Lokantasi"]
    assert len(snapshot["addresses"]) == 1 and len(snapshot["types"]) == 1
    assert db.fetch_one("merge/get_merge", conn=conn, merge_id=-1) is None


# --- list_merge_outcome --------------------------------------------------------------------

def test_merge_outcome_reports_what_happened_to_each_row(conn, world):
    """A hand-built merge with every outcome.

    target (approved)                       source (pending)
      name   Sakarya Lokantası 1960-2000      Sakarya Lokantasi 1970-1990   primary, conflicts -> demoted
      alias  Sakarya'nın Yeri, unknown        Sakarya'nın Yeri, unknown     identical          -> dropped
                                              Sakarya Aile Salonu, unknown  alias              -> moved
      address 1949-1979                       exact 1978-2000               overlaps 1978      -> trimmed to 1979-2000
                                              uncertain, certain 1955-1960  conflicts          -> dropped
      type   1960-1990                        1960-1970                     fully covered      -> dropped
                                              1990-2000                     after the target's -> moved
    """
    nb, restaurant = world["neighbourhood"], world["place_type"]
    other_type = make_place_type(conn, name=unique("Wedding hall"))

    target = make_bare_place(conn)
    add_name(conn, target, "Sakarya Lokantası", exact=("1960-01-01", "2000-01-01"))
    add_name(conn, target, "Sakarya'nın Yeri", is_primary=False)
    add_address(conn, target, nb, 39.94, 32.85, exact=("1949-01-01", "1979-01-01"))
    add_type(conn, target, restaurant, exact=("1960-01-01", "1990-01-01"))
    review_place(conn, target, world["curator"])

    source = make_bare_place(conn)
    demoted = add_name(conn, source, "Sakarya Lokantasi", exact=("1970-01-01", "1990-01-01"))
    dropped_name = add_name(conn, source, "Sakarya'nın Yeri", is_primary=False)
    moved_name = add_name(conn, source, "Sakarya Aile Salonu", is_primary=False)
    trimmed = add_address(conn, source, nb, 39.95, 32.86, address_text="Sakarya Caddesi 5",
                          exact=("1978-01-01", "2000-01-01"))
    dropped_address = add_address(conn, source, nb, 39.96, 32.87,
                                  start=("1950-01-01", "1955-01-01"), end=("1960-01-01", "1965-01-01"))
    dropped_type = add_type(conn, source, restaurant, exact=("1960-01-01", "1970-01-01"))
    moved_type = add_type(conn, source, other_type, exact=("1990-01-01", "2000-01-01"))

    merge_id = merge(conn, source, target, world["curator"])
    rows = db.fetch_all("merge/list_merge_outcome", conn=conn, merge_id=merge_id)
    outcome = {(r["kind"], r["row_id"]): r for r in rows}

    assert [r["kind"] for r in rows] == ["name"] * 3 + ["address"] * 2 + ["type"] * 2
    assert len(outcome) == 7

    assert outcome["name", demoted]["outcome"] == "demoted to alias"
    assert outcome["name", demoted]["is_primary"] is True
    assert outcome["name", demoted]["valid_period"] == daterange("1970-01-01", "1990-01-01")
    assert outcome["name", dropped_name]["outcome"] == "dropped"
    assert outcome["name", dropped_name]["current_place_id"] is None
    assert outcome["name", moved_name]["outcome"] == "moved"
    assert outcome["name", moved_name]["label"] == "Sakarya Aile Salonu"
    assert outcome["name", moved_name]["current_place_id"] == target

    address = outcome["address", trimmed]
    assert address["outcome"] == "trimmed"
    assert address["valid_period"] == daterange("1978-01-01", "2000-01-01")
    assert address["kept_period"] == daterange("1979-01-01", "2000-01-01")
    assert address["label"].startswith("Sakarya Caddesi 5, ")
    assert address["label"].endswith(", Altındağ")
    assert address["current_place_id"] == target
    gone = outcome["address", dropped_address]
    assert gone["outcome"] == "dropped"
    assert gone["valid_period"] is None
    assert (str(gone["start_earliest"]), str(gone["end_latest"])) == ("1950-01-01", "1965-01-01")

    assert outcome["type", dropped_type]["outcome"] == "dropped"
    assert outcome["type", moved_type]["outcome"] == "moved"
    assert outcome["type", moved_type]["kept_period"] is None
    assert outcome["type", moved_type]["is_primary"] is None


def test_merge_outcome_of_an_unknown_merge_is_empty(conn):
    assert db.fetch_all("merge/list_merge_outcome", conn=conn, merge_id=-1) == []
