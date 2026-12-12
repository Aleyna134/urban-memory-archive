"""The display filters: the demo marker and repeated address parts."""
from __future__ import annotations

from app.display import address, without_demo
from helpers import add_address, add_name, make_bare_place, make_neighbourhood, make_user, review_place, unique


def test_without_demo_removes_the_leading_marker_and_its_space():
    assert without_demo("[demo] A bookshop on the corner.") == "A bookshop on the corner."


def test_without_demo_keeps_text_without_the_marker():
    assert without_demo("A bookshop on the corner.") == "A bookshop on the corner."
    assert without_demo("Called [demo] by nobody.") == "Called [demo] by nobody."


def test_without_demo_passes_empty_values_through():
    assert without_demo(None) is None
    assert without_demo("") == ""


def test_address_drops_a_street_text_that_repeats_the_neighbourhood():
    assert address("Kızılay, Kızılay, Çankaya") == "Kızılay, Çankaya"
    assert address(["Kızılay", "Kızılay", "Çankaya"]) == "Kızılay, Çankaya"


def test_address_compares_parts_without_regard_to_case_or_spaces():
    assert address(["kızılay ", "Kızılay", "Çankaya"]) == "kızılay, Çankaya"


def test_address_leaves_out_empty_parts():
    assert address([None, "Ulus", "Altındağ"]) == "Ulus, Altındağ"
    assert address(["Atatürk Bulvarı 1", "", None]) == "Atatürk Bulvarı 1"
    assert address(None) == ""


def test_address_keeps_distinct_parts_in_order():
    assert address(["Konur Sokak 4", "Kızılay", "Çankaya"]) == "Konur Sokak 4, Kızılay, Çankaya"


def test_place_page_shows_the_description_without_the_marker_and_the_address_once(client, conn):
    curator = make_user(conn, "curator")
    place_id = make_bare_place(conn, description="[demo] A bookshop on the corner.")
    add_name(conn, place_id, unique("Bookshop"))
    quarter = unique("Quarter")
    add_address(conn, place_id, make_neighbourhood(conn, name=quarter, district="Çankaya"),
                address_text=quarter)
    review_place(conn, place_id, curator)

    page = client.get(f"/places/{place_id}")

    assert page.status_code == 200
    text = page.get_data(as_text=True)
    assert "A bookshop on the corner." in text
    assert "[demo]" not in text
    assert f"{quarter}, Çankaya" in text
    assert f"{quarter}, {quarter}" not in text
