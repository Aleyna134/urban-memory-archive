"""The reports page through the Flask route."""
from __future__ import annotations

from helpers import (
    make_neighbourhood,
    make_place,
    make_place_type,
    make_submission,
    make_user,
    unique,
)

CLOSED_LONG_AGO = ("1990-01-01", "2012-01-01")
OPEN_SINCE_2015 = ("2015-01-01", None)


def test_page_renders_for_anonymous_visitors(client):
    response = client.get("/reports")
    page = response.get_data(as_text=True)
    assert response.status_code == 200
    assert "Place types over the last 20 years" in page
    assert "Most remembered places" in page
    assert "Places without a verified source" in page
    assert "Choose a neighbourhood to see how its place types changed." in page


def test_chosen_neighbourhood_shows_each_type_with_its_trend(client, conn):
    reviewer_id = make_user(conn, "curator")
    neighbourhood_id = make_neighbourhood(conn)
    cinema_name = unique("Cinema")
    arcade_name = unique("Arcade")
    make_place(conn, unique("Old cinema"), neighbourhood_id, make_place_type(conn, name=cinema_name),
               exact=CLOSED_LONG_AGO, reviewer_id=reviewer_id)
    make_place(conn, unique("New arcade"), neighbourhood_id, make_place_type(conn, name=arcade_name),
               exact=OPEN_SINCE_2015, reviewer_id=reviewer_id)
    page = client.get("/reports", query_string={"neighbourhood_id": neighbourhood_id}).get_data(as_text=True)
    assert cinema_name in page
    assert arcade_name in page
    assert "declined" in page
    assert "grew" in page
    assert "<svg" in page
    assert "<title>" in page


def test_neighbourhood_without_approved_places_says_so(client, conn):
    neighbourhood_id = make_neighbourhood(conn)
    page = client.get("/reports", query_string={"neighbourhood_id": neighbourhood_id}).get_data(as_text=True)
    assert "No approved places are recorded for" in page
    assert "<svg" not in page


def test_pending_places_do_not_appear_in_the_trend(client, conn):
    neighbourhood_id = make_neighbourhood(conn)
    type_name = unique("Hidden type")
    make_place(conn, unique("Pending"), neighbourhood_id, make_place_type(conn, name=type_name),
               exact=OPEN_SINCE_2015)
    page = client.get("/reports", query_string={"neighbourhood_id": neighbourhood_id}).get_data(as_text=True)
    assert type_name not in page


def test_unknown_or_non_numeric_neighbourhood_shows_the_selector_only(client):
    for value in ("999999999", "abc", "", "1.5"):
        response = client.get("/reports", query_string={"neighbourhood_id": value})
        page = response.get_data(as_text=True)
        assert response.status_code == 200
        assert "Choose a neighbourhood to see how its place types changed." in page


def test_most_remembered_lists_places_with_their_counts(client, conn):
    reviewer_id = make_user(conn, "curator")
    author_id = make_user(conn)
    name = unique("Remembered")
    place_id = make_place(conn, name, make_neighbourhood(conn), make_place_type(conn),
                          exact=CLOSED_LONG_AGO, reviewer_id=reviewer_id)
    for _ in range(2):
        make_submission(conn, author_id, [place_id], reviewer_id=reviewer_id)
    page = client.get("/reports").get_data(as_text=True)
    assert f'<a href="/places/{place_id}">{name}</a>' in page
    assert "<strong>2</strong>" in page


def test_place_with_only_a_memory_is_listed_without_a_verified_source(client, conn):
    reviewer_id = make_user(conn, "curator")
    author_id = make_user(conn)
    name = unique("Unsourced")
    place_id = make_place(conn, name, make_neighbourhood(conn), make_place_type(conn),
                          exact=CLOSED_LONG_AGO, reviewer_id=reviewer_id)
    make_submission(conn, author_id, [place_id], kind="memory", reviewer_id=reviewer_id)
    page = client.get("/reports").get_data(as_text=True)
    assert f'<a href="/places/{place_id}">{name}</a>' in page
    assert "1990-01-01" in page


def test_place_with_an_approved_photo_is_not_listed_without_a_verified_source(client, conn):
    reviewer_id = make_user(conn, "curator")
    author_id = make_user(conn)
    name = unique("Sourced")
    place_id = make_place(conn, name, make_neighbourhood(conn), make_place_type(conn),
                          exact=CLOSED_LONG_AGO, reviewer_id=reviewer_id)
    make_submission(conn, author_id, [place_id], kind="photo", reviewer_id=reviewer_id)
    page = client.get("/reports").get_data(as_text=True)
    unsourced_section = page.split("Places without a verified source", 1)[1]
    assert name not in unsourced_section
