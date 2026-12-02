"""Routes that merge two places and show the merge history."""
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
    target = make_place(conn, "Deniz Kitabevi", neighbourhood, place_type, LAT, LON, reviewer_id=curator)
    source = make_place(conn, "Deniz Kitap Evi", neighbourhood, place_type, LAT + 0.0005, LON)
    add_name(conn, source, "Denizin Dükkanı", is_primary=False)
    return {"curator": curator, "source": source, "target": target}


def merge_form(world, **overrides) -> dict:
    return {"source_id": world["source"], "target_id": world["target"], "note": "Same shop", **overrides}


def test_merge_through_the_form(client, login, world):
    login(world["curator"])

    response = client.post("/merges", data=merge_form(world))

    assert response.status_code == 302
    assert "/merges/" in response.headers["Location"]
    old_url = client.get(f"/places/{world['source']}")
    assert old_url.status_code in (301, 302, 303, 307, 308)
    assert f"/places/{world['target']}" in old_url.headers["Location"]
    target_page = client.get(f"/places/{world['target']}").get_data(as_text=True)
    assert "Deniz Kitap Evi" in target_page


def test_merge_page_shows_outcomes_and_the_note(client, login, world):
    login(world["curator"])
    location = client.post("/merges", data=merge_form(world)).headers["Location"]

    response = client.get(location)
    page = response.get_data(as_text=True)

    assert response.status_code == 200
    assert "Same shop" in page
    assert "Deniz Kitap Evi" in page and "Denizin Dükkanı" in page
    assert "moved" in page or "demoted to alias" in page


def test_refused_merge_shows_the_database_message_and_changes_nothing(client, login, conn, world):
    pending_target = world["source"]
    approved_source = world["target"]
    login(world["curator"])

    response = client.post("/merges", follow_redirects=True,
                           data=merge_form(world, source_id=approved_source, target_id=pending_target))

    assert "approved place cannot be merged into a pending one" in response.get_data(as_text=True)
    status = conn.execute("SELECT status FROM place WHERE place_id = %s", (approved_source,)).fetchone()
    assert status["status"] == "active"
    assert conn.execute("SELECT count(*) AS n FROM place_merge WHERE source_place_id = %s",
                        (approved_source,)).fetchone()["n"] == 0


def test_merge_with_invalid_ids_is_a_bad_request(client, login, world):
    login(world["curator"])

    assert client.post("/merges", data=merge_form(world, source_id="abc")).status_code == 400
    assert client.post("/merges", data={"target_id": world["target"]}).status_code == 400


def test_history_lists_the_merge(client, login, conn, world):
    merge_id = merge_places(conn, world["source"], world["target"], world["curator"], "Same shop")
    login(world["curator"])

    page = client.get("/merges").get_data(as_text=True)

    assert f"/merges/{merge_id}" in page
    assert "Deniz Kitap Evi" in page and "Same shop" in page
    assert f"/places/{world['target']}" in page


def test_unknown_merge_is_not_found(client, login, world):
    login(world["curator"])

    assert client.get("/merges/999999999").status_code == 404


def test_access_is_limited_to_curators_and_admins(client, login, conn, world):
    merge_id = merge_places(conn, world["source"], world["target"], world["curator"])
    pages = ["/merges", f"/merges/{merge_id}"]
    for url in pages:
        assert client.get(url).status_code == 302
    assert client.post("/merges", data=merge_form(world)).status_code == 302

    login(make_user(conn))
    for url in pages:
        assert client.get(url).status_code == 403
    assert client.post("/merges", data=merge_form(world)).status_code == 403
