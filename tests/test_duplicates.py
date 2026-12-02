"""Query tests for duplicate detection (app/sql/duplicates/).

Every test builds its own places in a neighbourhood placed far away from the
seeded Ankara coordinates (around 10° N, 10° E), so no seeded place can be
within the distance threshold of them; the tests look only at pairs made of
their own places. The test transaction is rolled back afterwards.
"""
from __future__ import annotations

import psycopg.errors as pg
import pytest

from app import db
from tests.helpers import (add_address, add_name, log_entries, make_neighbourhood, make_place,
                           make_place_type, make_submission, make_user, merge_places, rejected,
                           review_place, unique)

# One degree of latitude is about 111.2 km, so 0.0005° is about 56 m.
LAT, LON = 10.0, 10.0


@pytest.fixture
def world(conn):
    return {
        "curator": make_user(conn, "curator"),
        "contributor": make_user(conn),
        "neighbourhood": make_neighbourhood(conn, name=unique("Far away"), district="Elsewhere"),
        "place_type": make_place_type(conn, name=unique("Bookshop")),
    }


def place(conn, world, name, lat=LAT, lon=LON, approved=True) -> int:
    return make_place(conn, name, world["neighbourhood"], world["place_type"], lat, lon,
                      reviewer_id=world["curator"] if approved else None)


def candidates(conn, place_ids, min_similarity=0.5, max_km=0.5) -> list[dict]:
    """Candidate rows whose two places are both among place_ids, in query order."""
    ids = set(place_ids)
    rows = db.fetch_all("duplicates/list_candidates", conn=conn,
                        min_similarity=min_similarity, max_km=max_km)
    return [r for r in rows if r["place_a_id"] in ids and r["place_b_id"] in ids]


def dismiss(conn, a, b, actor) -> dict | None:
    return db.fetch_one("duplicates/dismiss_pair", conn=conn,
                        place_a_id=a, place_b_id=b, actor_id=actor)


# --- list_candidates -----------------------------------------------------------------

def test_similar_names_close_together_are_found(conn, world):
    a = place(conn, world, "Deniz Kitabevi")
    b = place(conn, world, "Deniz Kitap Evi", lat=LAT + 0.0005, approved=False)

    [row] = candidates(conn, [a, b])

    assert (row["place_a_id"], row["place_b_id"]) == (a, b)
    assert row["place_a_name"] == "Deniz Kitabevi"
    assert row["place_b_name"] == "Deniz Kitap Evi"
    assert (row["place_a_review_status"], row["place_b_review_status"]) == ("approved", "pending")
    assert (row["best_name_a"], row["best_name_b"]) == ("Deniz Kitabevi", "Deniz Kitap Evi")
    assert 0.5 <= row["similarity"] < 1
    assert float(row["distance_km"]) == pytest.approx(0.056, abs=0.001)


def test_similar_names_far_apart_are_not_found(conn, world):
    a = place(conn, world, "Kervan Pastanesi")
    b = place(conn, world, "Kervan Pastanesi", lat=LAT + 0.05)  # about 5.6 km north

    assert candidates(conn, [a, b]) == []
    [row] = candidates(conn, [a, b], max_km=10)
    assert float(row["distance_km"]) == pytest.approx(5.56, abs=0.01)


def test_different_names_at_the_same_spot_are_not_found(conn, world):
    a = place(conn, world, "Kahve Durağı")
    b = place(conn, world, "Atölye 12 Kafe")

    assert candidates(conn, [a, b], min_similarity=0.3) == []


def test_names_are_compared_without_case_and_turkish_letters(conn, world):
    a = place(conn, world, "KIZILAY KİTABEVİ")
    b = place(conn, world, "Kizilay Kitabevi")

    [row] = candidates(conn, [a, b])

    assert row["similarity"] == 1
    assert (row["best_name_a"], row["best_name_b"]) == ("KIZILAY KİTABEVİ", "Kizilay Kitabevi")


def test_each_pair_appears_once_with_its_best_names(conn, world):
    # Several name combinations match: former names, aliases and current names.
    a = place(conn, world, "Yıldız Pastanesi")
    add_name(conn, a, "Yıldız Pastane", is_primary=False)
    add_name(conn, a, "Eski Yıldız Pastanesi", is_primary=False)
    b = place(conn, world, "Yildiz Pastahanesi")
    add_name(conn, b, "Yıldız Pastanesi", is_primary=False)

    rows = candidates(conn, [a, b])

    assert len(rows) == 1
    [row] = rows
    assert row["place_a_id"] < row["place_b_id"]
    assert row["similarity"] == 1
    assert row["best_name_a"] == "Yıldız Pastanesi"
    assert row["best_name_b"] == "Yıldız Pastanesi"
    assert row["place_b_name"] == "Yildiz Pastahanesi"


def test_a_former_name_matches(conn, world):
    a = place(conn, world, "Çınar Pasajı")
    add_name(conn, a, "Çınar Sinemaları", is_primary=False)
    b = place(conn, world, "Çınar Sineması", lon=LON + 0.001)

    [row] = candidates(conn, [a, b])

    assert row["best_name_a"] == "Çınar Sinemaları"
    assert row["place_a_name"] == "Çınar Pasajı"


def test_order_is_similarity_then_distance(conn, world):
    a = place(conn, world, "Gül Pastanesi")
    near = place(conn, world, "Gül Pastane", lat=LAT + 0.0001)
    far = place(conn, world, "Gül Pastane", lat=LAT + 0.0030)
    exact = place(conn, world, "Gül Pastanesi", lat=LAT + 0.0040)

    rows = candidates(conn, [a, near, far, exact])
    by_pair = [(r["place_a_id"], r["place_b_id"]) for r in rows]

    # identical names first: (near, far) at about 320 m, then (a, exact) at 445 m
    assert by_pair[:2] == [(near, far), (a, exact)]
    assert [r["similarity"] for r in rows[:2]] == [1, 1]
    # equal similarity below 1: the closer pair first
    assert by_pair.index((a, near)) < by_pair.index((a, far))
    similarities = [r["similarity"] for r in rows]
    assert similarities == sorted(similarities, reverse=True)


def test_thresholds_are_applied(conn, world):
    a = place(conn, world, "Deniz Kitabevi")
    b = place(conn, world, "Deniz Kitap Evi", lat=LAT + 0.0005)
    [row] = candidates(conn, [a, b])

    assert candidates(conn, [a, b], min_similarity=float(row["similarity"]) + 0.01) == []
    assert candidates(conn, [a, b], max_km=0.05) == []


def test_a_dismissed_pair_disappears(conn, world):
    a = place(conn, world, "Tunalı Kahve Evi")
    b = place(conn, world, "Tunalı Kahve", lat=LAT + 0.001)
    assert len(candidates(conn, [a, b])) == 1

    assert dismiss(conn, b, a, world["curator"]) is not None

    assert candidates(conn, [a, b]) == []


def test_merged_places_never_appear(conn, world):
    a = place(conn, world, "Karanfil Kitabevi")
    b = place(conn, world, "Karanfil Kitap Evi", approved=False)
    c = place(conn, world, "Karanfil Kitapevi", approved=False)
    assert len(candidates(conn, [a, b, c])) == 3

    merge_places(conn, b, a, world["curator"])

    rows = candidates(conn, [a, b, c])
    assert [(r["place_a_id"], r["place_b_id"]) for r in rows] == [(a, c)]


def test_rejected_places_are_left_out(conn, world):
    a = place(conn, world, "Sahaf Dünyası")
    b = place(conn, world, "Sahaf Dunyasi", approved=False)
    review_place(conn, b, world["curator"], decision="rejected")

    assert candidates(conn, [a, b]) == []


def test_a_place_without_an_address_is_not_a_candidate(conn, world):
    a = place(conn, world, "Ankara Palas Lokantası")
    b = make_place(conn, "Ankara Palas Lokantasi", world["neighbourhood"], world["place_type"])
    conn.execute("DELETE FROM place_address WHERE place_id = %s", (b,))

    assert candidates(conn, [a, b], max_km=20000) == []


# --- get_pair ------------------------------------------------------------------------

def test_get_pair_shows_both_places_in_the_order_asked(conn, world):
    a = place(conn, world, "Deniz Kitabevi")
    add_name(conn, a, "Deniz Kitapçısı", is_primary=False)
    add_address(conn, a, world["neighbourhood"], LAT, LON + 0.01, exact=("1950-01-01", "1960-01-01"))
    b = place(conn, world, "Deniz Kitap Evi", lat=LAT + 0.0005, approved=False)
    make_submission(conn, world["contributor"], [b], reviewer_id=world["curator"])
    make_submission(conn, world["contributor"], [b])

    rows = db.fetch_all("duplicates/get_pair", conn=conn, place_a_id=b, place_b_id=a)

    assert [(r["side"], r["place_id"]) for r in rows] == [("a", b), ("b", a)]
    by_id = {r["place_id"]: r for r in rows}
    assert by_id[a]["current_name"] == "Deniz Kitabevi"
    assert by_id[a]["latitude"] == LAT and by_id[a]["longitude"] == LON
    assert (by_id[a]["name_count"], by_id[a]["address_count"], by_id[a]["type_count"]) == (2, 2, 1)
    assert by_id[a]["review_status"] == "approved"
    assert by_id[b]["review_status"] == "pending"
    assert (by_id[b]["submission_count"], by_id[b]["approved_submission_count"]) == (2, 1)
    assert (by_id[a]["submission_count"], by_id[a]["approved_submission_count"]) == (0, 0)
    for row in rows:
        assert row["status"] == "active"
        assert row["district"] == "Elsewhere"
        assert float(row["distance_km"]) == pytest.approx(0.056, abs=0.001)
        assert row["similarity"] >= 0.5
        assert row["is_dismissed"] is False


def test_get_pair_reports_dismissal_and_creator(conn, world):
    creator = make_user(conn, username=unique("creator"))
    a = place(conn, world, "Mavi Kafe")
    b = make_place(conn, "Mavi Cafe", world["neighbourhood"], world["place_type"], LAT, LON,
                   created_by=creator)
    dismiss(conn, a, b, world["curator"])

    rows = db.fetch_all("duplicates/get_pair", conn=conn, place_a_id=a, place_b_id=b)

    assert all(r["is_dismissed"] for r in rows)
    assert rows[1]["created_by"] == creator
    assert rows[1]["created_by_username"].startswith("creator")
    assert rows[0]["created_by_username"] is None


def test_get_pair_with_one_id_twice_returns_nothing(conn, world):
    a = place(conn, world, "Mavi Kafe")

    assert db.fetch_all("duplicates/get_pair", conn=conn, place_a_id=a, place_b_id=a) == []


# --- dismiss_pair --------------------------------------------------------------------

def test_dismissal_stores_the_smaller_id_first_and_is_logged_once(conn, world):
    a = place(conn, world, "Kuğu Kahve")
    b = place(conn, world, "Kugu Kahvesi")

    row = dismiss(conn, b, a, world["curator"])

    assert (row["place_a_id"], row["place_b_id"]) == (a, b)
    assert row["dismissed_by"] == world["curator"]
    stored = conn.execute("SELECT place_a_id, place_b_id FROM duplicate_dismissal "
                          "WHERE %s IN (place_a_id, place_b_id)", (a,)).fetchall()
    assert stored == [{"place_a_id": a, "place_b_id": b}]
    [entry] = log_entries(conn, "place", a, "duplicate_dismissed")
    assert entry["log_id"] == row["log_id"]
    assert entry["actor_id"] == world["curator"]
    assert str(a) in entry["note"] and str(b) in entry["note"]
    assert log_entries(conn, "place", b, "duplicate_dismissed") == []


def test_an_admin_may_dismiss(conn, world):
    admin = make_user(conn, "admin")
    a = place(conn, world, "Kuğu Kahve")
    b = place(conn, world, "Kugu Kahvesi")

    assert dismiss(conn, a, b, admin)["dismissed_by"] == admin


@pytest.mark.parametrize("role, is_active", [("contributor", True), ("curator", False)])
def test_dismissal_by_a_user_without_the_role_does_nothing(conn, world, role, is_active):
    actor = make_user(conn, role, is_active=is_active)
    a = place(conn, world, "Kuğu Kahve")
    b = place(conn, world, "Kugu Kahvesi")

    assert dismiss(conn, a, b, actor) is None

    assert conn.execute("SELECT count(*) AS n FROM duplicate_dismissal "
                        "WHERE place_a_id = %s", (a,)).fetchone()["n"] == 0
    assert log_entries(conn, "place", a, "duplicate_dismissed") == []
    assert len(candidates(conn, [a, b])) == 1


def test_a_pair_cannot_be_dismissed_twice(conn, world):
    a = place(conn, world, "Kuğu Kahve")
    b = place(conn, world, "Kugu Kahvesi")
    dismiss(conn, a, b, world["curator"])

    with rejected(conn, pg.UniqueViolation):
        dismiss(conn, b, a, world["curator"])

    assert len(log_entries(conn, "place", a, "duplicate_dismissed")) == 1


def test_a_merged_place_cannot_be_dismissed(conn, world):
    a = place(conn, world, "Kuğu Kahve")
    b = place(conn, world, "Kugu Kahvesi", approved=False)
    c = place(conn, world, "Kuğu Kahvecisi")
    merge_places(conn, b, a, world["curator"])

    with rejected(conn, pg.CheckViolation):
        dismiss(conn, b, c, world["curator"])

    assert log_entries(conn, "place", min(b, c), "duplicate_dismissed") == []


def test_a_place_cannot_be_dismissed_against_itself(conn, world):
    a = place(conn, world, "Kuğu Kahve")

    with rejected(conn, pg.CheckViolation):
        dismiss(conn, a, a, world["curator"])
