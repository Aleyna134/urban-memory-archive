"""The map page and its JSON through the Flask routes."""
from __future__ import annotations

import re

from helpers import (
    add_address,
    add_name,
    add_type,
    make_bare_place,
    make_neighbourhood,
    make_place,
    make_place_type,
    make_user,
    review_place,
    unique,
)


def _by_name(payload: dict) -> dict:
    return {place["name"]: place for place in payload["places"]}


def test_page_renders_for_anonymous_visitors_with_the_year_range(client, conn):
    reviewer_id = make_user(conn, "curator")
    make_place(conn, unique("Old shop"), make_neighbourhood(conn), make_place_type(conn),
               exact=("1850-01-01", "1860-01-01"), reviewer_id=reviewer_id)
    response = client.get("/map?year=1855")
    page = response.get_data(as_text=True)
    assert response.status_code == 200
    assert 'type="range" min="' in page
    assert 'min="1850"' in page
    assert 'value="1855"' in page
    assert "confirmed," in page
    assert "possibly active in 1855" in page


def test_page_lists_the_places_of_the_year_without_scripts(client, conn):
    reviewer_id = make_user(conn, "curator")
    name = unique("Listed")
    make_place(conn, name, make_neighbourhood(conn), make_place_type(conn),
               exact=("1850-01-01", "1860-01-01"), reviewer_id=reviewer_id)
    assert name in client.get("/map?year=1852").get_data(as_text=True)
    assert name not in client.get("/map?year=1870").get_data(as_text=True)


def test_invalid_year_on_the_page_falls_back_to_a_year_in_range(client):
    response = client.get("/map?year=soon")
    assert response.status_code == 200


def test_year_outside_the_calendar_on_the_page_falls_back_to_the_default_year(client):
    default = client.get("/map")
    default_year = re.search(r'name="year" min="\d+" max="\d+" value="(\d+)"',
                             default.get_data(as_text=True)).group(1)
    for year in ("0", "-1", "10000", "2147483647"):
        response = client.get(f"/map?year={year}")
        page = response.get_data(as_text=True)
        assert response.status_code == 200
        assert f'value="{default_year}" data-year-number' in page
        assert f"possibly active in {default_year}" in page


def test_api_marks_a_place_confirmed_inside_its_exact_lifetime(client, conn):
    reviewer_id = make_user(conn, "curator")
    name = unique("Exact")
    make_place(conn, name, make_neighbourhood(conn), make_place_type(conn),
               exact=("1850-01-01", "1860-01-01"), reviewer_id=reviewer_id)
    inside = client.get("/api/map?year=1855").get_json()
    assert inside["year"] == 1855
    assert _by_name(inside)[name]["certainty"] == "confirmed"
    assert inside["confirmed"] >= 1
    assert name not in _by_name(client.get("/api/map?year=1861").get_json())


def test_api_marks_a_place_possible_in_a_year_only_its_possible_period_covers(client, conn):
    reviewer_id = make_user(conn, "curator")
    name = unique("Uncertain")
    make_place(conn, name, make_neighbourhood(conn), make_place_type(conn),
               start=("1851-01-01", "1853-12-31"), end=("1858-01-01", "1859-12-31"),
               reviewer_id=reviewer_id)
    payload = client.get("/api/map?year=1852").get_json()
    assert _by_name(payload)[name]["certainty"] == "possible"
    assert payload["possible"] >= 1
    assert _by_name(client.get("/api/map?year=1855").get_json())[name]["certainty"] == "confirmed"


def test_api_returns_coordinates_as_numbers(client, conn):
    reviewer_id = make_user(conn, "curator")
    name = unique("Located")
    make_place(conn, name, make_neighbourhood(conn), make_place_type(conn),
               latitude=39.9101, longitude=32.8402,
               exact=("1850-01-01", "1860-01-01"), reviewer_id=reviewer_id)
    place = _by_name(client.get("/api/map?year=1855").get_json())[name]
    assert place["latitude"] == 39.9101
    assert place["longitude"] == 32.8402


def test_type_filter_narrows_the_result(client, conn):
    reviewer_id = make_user(conn, "curator")
    neighbourhood_id = make_neighbourhood(conn)
    cinema_type = make_place_type(conn)
    bakery_type = make_place_type(conn)
    cinema = unique("Cinema")
    bakery = unique("Bakery")
    make_place(conn, cinema, neighbourhood_id, cinema_type,
               exact=("1850-01-01", "1860-01-01"), reviewer_id=reviewer_id)
    make_place(conn, bakery, neighbourhood_id, bakery_type,
               exact=("1850-01-01", "1860-01-01"), reviewer_id=reviewer_id)
    both = _by_name(client.get("/api/map?year=1855").get_json())
    assert cinema in both and bakery in both
    only_cinemas = _by_name(client.get(f"/api/map?year=1855&type={cinema_type}").get_json())
    assert cinema in only_cinemas
    assert bakery not in only_cinemas


def test_pending_places_are_absent(client, conn):
    neighbourhood_id = make_neighbourhood(conn)
    name = unique("Pending")
    place_id = make_bare_place(conn, exact=("1850-01-01", "1860-01-01"))
    add_name(conn, place_id, name, exact=("1850-01-01", "1860-01-01"))
    add_address(conn, place_id, neighbourhood_id, exact=("1850-01-01", "1860-01-01"))
    add_type(conn, place_id, make_place_type(conn), exact=("1850-01-01", "1860-01-01"))
    assert name not in _by_name(client.get("/api/map?year=1855").get_json())
    review_place(conn, place_id, make_user(conn, "curator"))
    assert name in _by_name(client.get("/api/map?year=1855").get_json())


def test_api_rejects_a_missing_or_non_integer_year(client):
    for query in ("", "?year=", "?year=abc", "?year=1985.5"):
        response = client.get("/api/map" + query)
        assert response.status_code == 400
        assert "year" in response.get_json()["error"]


def test_api_rejects_a_non_integer_type(client):
    response = client.get("/api/map?year=1985&type=cinema")
    assert response.status_code == 400
    assert "type" in response.get_json()["error"]


def test_api_accepts_a_year_outside_the_range(client):
    response = client.get("/api/map?year=1000")
    assert response.status_code == 200
    assert response.get_json()["year"] == 1000


def test_api_accepts_the_first_and_last_calendar_year(client):
    for year in (1, 9999):
        response = client.get(f"/api/map?year={year}")
        assert response.status_code == 200
        assert response.get_json()["year"] == year


def test_api_rejects_a_year_outside_the_calendar(client):
    for year in ("0", "-1", "10000", "2147483647"):
        response = client.get(f"/api/map?year={year}")
        assert response.status_code == 400
        assert response.get_json()["error"] == "year must be between 1 and 9999"
