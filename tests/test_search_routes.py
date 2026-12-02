"""The search page and the place-picker endpoint through the Flask routes."""
from __future__ import annotations

from helpers import (
    add_name,
    make_neighbourhood,
    make_place,
    make_place_type,
    make_user,
    unique,
)

LIFETIME = ("1970-01-01", "1990-01-01")


def public_place(conn, name, **kwargs) -> int:
    reviewer_id = make_user(conn, "curator")
    return make_place(conn, name, make_neighbourhood(conn), make_place_type(conn),
                      exact=LIFETIME, reviewer_id=reviewer_id, **kwargs)


def test_search_page_renders_without_filters(client):
    response = client.get("/search")
    assert response.status_code == 200
    assert b"Search places" in response.data


def test_name_search_shows_the_former_name_that_matched(client, conn):
    current = unique("Arcade")
    former = unique("Cinema")
    place_id = public_place(conn, current)
    add_name(conn, place_id, former, is_primary=False)
    response = client.get("/search", query_string={"name": former})
    page = response.get_data(as_text=True)
    assert response.status_code == 200
    assert f'href="/places/{place_id}"' in page
    assert "matched on former name/alias" in page
    assert former in page


def test_year_filter_shows_the_certainty_badge(client, conn):
    name = unique("Cinema")
    public_place(conn, name)
    page = client.get("/search", query_string={"name": name, "year": "1980"}).get_data(as_text=True)
    assert "badge-confirmed" in page
    after_closing = client.get("/search", query_string={"name": name, "year": "1995"})
    assert "0</strong> places found" in after_closing.get_data(as_text=True)


def test_type_filter_follows_the_places_history(client, conn):
    name = unique("Cinema")
    place_id = public_place(conn, name)
    type_id = conn.execute(
        "SELECT place_type_id FROM place_type_assignment WHERE place_id = %s", (place_id,)
    ).fetchone()["place_type_id"]
    page = client.get("/search", query_string={"name": name, "type": type_id}).get_data(as_text=True)
    assert f'href="/places/{place_id}"' in page


def test_non_numeric_filters_show_a_message_instead_of_failing(client):
    response = client.get("/search", query_string={"year": "nineteen", "type": "x"})
    page = response.get_data(as_text=True)
    assert response.status_code == 200
    assert "The year must be a whole number." in page
    assert "The type must be a whole number." in page
    assert "places found" not in page


def test_year_outside_the_calendar_shows_a_message_about_the_year(client):
    for year in ("0", "-1", "10000", "2147483647"):
        response = client.get("/search", query_string={"year": year})
        page = response.get_data(as_text=True)
        assert response.status_code == 200
        assert "The year must be between 1 and 9999." in page
        assert "places found" not in page


def test_first_and_last_calendar_year_are_searched(client):
    for year in ("1", "9999"):
        page = client.get("/search", query_string={"year": year}).get_data(as_text=True)
        assert "places found" in page
        assert "The year must be" not in page


def test_pending_places_are_not_listed(client, conn):
    name = unique("Cinema")
    make_place(conn, name, make_neighbourhood(conn), make_place_type(conn), exact=LIFETIME)
    page = client.get("/search", query_string={"name": name}).get_data(as_text=True)
    assert "0</strong> places found" in page
    assert client.get("/api/places/search", query_string={"name": name}).get_json() == []


def test_picker_endpoint_returns_the_place(client, conn):
    name = unique("Cinema")
    place_id = public_place(conn, name)
    rows = client.get("/api/places/search", query_string={"name": name}).get_json()
    assert [row["place_id"] for row in rows] == [place_id]
    assert set(rows[0]) == {"place_id", "name", "matched_name", "neighbourhood", "place_type"}
    assert rows[0]["name"] == name


def test_picker_endpoint_without_a_name_returns_nothing(client):
    assert client.get("/api/places/search").get_json() == []
