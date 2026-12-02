"""Routes of the duplicate candidate list, comparison page and dismissal.

Places are built far from the seeded Ankara coordinates (around 10° N, 10° E)
so only the test's own places can be candidates of each other.
"""
from __future__ import annotations

import pytest

from tests.helpers import (add_name, make_neighbourhood, make_place, make_place_type, make_user,
                           merge_places, unique)

LAT, LON = 10.0, 10.0


@pytest.fixture
def world(conn):
    curator = make_user(conn, "curator")
    neighbourhood = make_neighbourhood(conn, name=unique("Far away"), district="Elsewhere")
    place_type = make_place_type(conn, name=unique("Bookshop"))
    return {"curator": curator, "neighbourhood": neighbourhood, "place_type": place_type}


def place(conn, world, name, lat=LAT, approved=True) -> int:
    return make_place(conn, name, world["neighbourhood"], world["place_type"], lat, LON,
                      reviewer_id=world["curator"] if approved else None)


@pytest.fixture
def pair(conn, world):
    a = place(conn, world, "Deniz Kitabevi")
    b = place(conn, world, "Deniz Kitap Evi", lat=LAT + 0.0005, approved=False)
    return a, b


def test_list_shows_close_similar_pair_and_not_a_far_one(client, login, conn, world, pair):
    a, b = pair
    far = place(conn, world, "Deniz Kitabevi", lat=LAT + 0.05)
    login(world["curator"])

    page = client.get("/duplicates").get_data(as_text=True)

    assert f"/duplicates/{a}/{b}" in page
    assert "pending" in page
    assert "56 m" in page
    assert f"/duplicates/{a}/{far}" not in page


def test_thresholds_from_the_query_string_apply(client, login, conn, world, pair):
    a, b = pair
    far = place(conn, world, "Deniz Kitabevi", lat=LAT + 0.05)
    login(world["curator"])

    page = client.get("/duplicates?max_km=10").get_data(as_text=True)
    assert f"/duplicates/{a}/{far}" in page
    assert "5.56 km" in page

    strict = client.get("/duplicates?min_similarity=1").get_data(as_text=True)
    assert f"/duplicates/{a}/{b}" not in strict


@pytest.mark.parametrize("query", ["min_similarity=0.1", "min_similarity=abc", "max_km=0",
                                   "max_km=51", "max_km=nan"])
def test_invalid_thresholds_fall_back_with_a_message(client, login, world, pair, query):
    a, b = pair
    login(world["curator"])

    page = client.get(f"/duplicates?{query}").get_data(as_text=True)

    assert "is used." in page
    assert f"/duplicates/{a}/{b}" in page


def test_access_is_limited_to_curators_and_admins(client, login, conn, world, pair):
    a, b = pair
    urls = ["/duplicates", f"/duplicates/{a}/{b}"]
    for url in urls:
        assert client.get(url).status_code == 302
    assert client.post(f"/duplicates/{a}/{b}/dismiss").status_code == 302

    login(make_user(conn))
    for url in urls:
        assert client.get(url).status_code == 403
    assert client.post(f"/duplicates/{a}/{b}/dismiss").status_code == 403

    login(make_user(conn, "admin"))
    assert client.get("/duplicates").status_code == 200


def test_comparison_page_shows_both_places(client, login, conn, world, pair):
    a, b = pair
    add_name(conn, b, "Kitapçı Deniz", is_primary=False)
    login(world["curator"])

    response = client.get(f"/duplicates/{a}/{b}")
    page = response.get_data(as_text=True)

    assert response.status_code == 200
    assert "Deniz Kitabevi" in page and "Deniz Kitap Evi" in page and "Kitapçı Deniz" in page
    assert "Merge #{} into #{}".format(a, b) in page
    assert "Merge #{} into #{}".format(b, a) in page
    assert "Not duplicates" in page


def test_comparison_of_unknown_places_is_not_found(client, login, world, pair):
    a, _ = pair
    login(world["curator"])

    assert client.get(f"/duplicates/{a}/999999999").status_code == 404
    assert client.get(f"/duplicates/{a}/{a}").status_code == 404


def test_comparison_of_a_merged_place_offers_no_actions(client, login, conn, world, pair):
    a, b = pair
    merge_places(conn, b, a, world["curator"])
    login(world["curator"])

    page = client.get(f"/duplicates/{a}/{b}").get_data(as_text=True)

    assert "has been merged into" in page
    assert "Not duplicates" not in page
    assert 'action="/merges"' not in page


def test_dismiss_removes_the_pair_and_a_second_dismiss_shows_the_database_message(
        client, login, world, pair):
    a, b = pair
    login(world["curator"])

    response = client.post(f"/duplicates/{a}/{b}/dismiss")
    assert response.status_code == 302 and response.headers["Location"].endswith("/duplicates")
    assert f"/duplicates/{a}/{b}" not in client.get("/duplicates").get_data(as_text=True)

    again = client.post(f"/duplicates/{b}/{a}/dismiss", follow_redirects=True)
    assert "already been dismissed" in again.get_data(as_text=True)
