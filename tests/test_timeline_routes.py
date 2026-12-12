"""The place page (/places/<id>) through the Flask routes."""
from __future__ import annotations

import re

from app import db
from helpers import (
    add_address,
    add_name,
    add_type,
    make_bare_place,
    make_neighbourhood,
    make_place,
    make_place_type,
    make_submission,
    make_user,
    merge_places,
    review_place,
    unique,
)


def approved_place(conn, curator, name=None, created_by=None):
    return make_place(conn, name or unique("Cinema"), make_neighbourhood(conn),
                      make_place_type(conn), reviewer_id=curator, created_by=created_by,
                      exact=("1970-01-01", "1990-01-01"))


def test_page_lists_names_addresses_and_types_in_timeline_order(client, conn):
    curator = make_user(conn, "curator")
    place_id = make_bare_place(conn, exact=("1940-01-01", None))
    neighbourhood = make_neighbourhood(conn, name=unique("Quarter"))
    first, second = unique("OldName"), unique("NewName")
    add_name(conn, place_id, first, exact=("1950-01-01", "1960-01-01"))
    add_name(conn, place_id, second, exact=("1960-01-01", None))
    add_address(conn, place_id, neighbourhood, address_text="Main street 1",
                exact=("1950-01-01", None))
    type_name = unique("kind")
    add_type(conn, place_id, make_place_type(conn, name=type_name), exact=("1955-01-01", None))
    review_place(conn, place_id, curator)

    page = client.get(f"/places/{place_id}")

    assert page.status_code == 200
    text = page.get_data(as_text=True)
    timeline = text[text.index('<ol class="tl">'):text.index("</ol>")]
    positions = [timeline.index(item) for item in (first, "Main street 1", type_name, second)]
    assert positions == sorted(positions)
    assert "Renamed" in timeline
    assert "Today" in timeline
    assert "data-place-map" in text


def test_page_without_known_dates_lists_them_as_undated_and_shows_no_map(client, conn):
    curator = make_user(conn, "curator")
    place_id = make_bare_place(conn)
    name = unique("Nameless")
    add_name(conn, place_id, name)
    review_place(conn, place_id, curator)

    page = client.get(f"/places/{place_id}")

    assert page.status_code == 200
    assert b'<ol class="tl">' not in page.data
    assert b"Date unknown" in page.data
    assert name.encode() in page.data
    assert b"period unknown" in page.data
    assert b"data-place-map" not in page.data


def test_pending_place_is_hidden_from_others(client, conn, login):
    creator = make_user(conn, "contributor")
    other = make_user(conn, "contributor")
    curator = make_user(conn, "curator")
    name = unique("Pending")
    place_id = make_place(conn, name, make_neighbourhood(conn), make_place_type(conn),
                          created_by=creator, exact=("1970-01-01", None))

    assert client.get(f"/places/{place_id}").status_code == 404
    login(other)
    assert client.get(f"/places/{place_id}").status_code == 404
    login(creator)
    own = client.get(f"/places/{place_id}")
    assert own.status_code == 200
    assert name.encode() in own.data
    assert b"badge-pending" in own.data
    assert f"/places/{place_id}/edit".encode() in own.data
    login(curator)
    assert client.get(f"/places/{place_id}").status_code == 200


def test_edit_and_submit_links_depend_on_the_viewer(client, conn, login):
    curator = make_user(conn, "curator")
    visitor = make_user(conn, "contributor")
    place_id = approved_place(conn, curator)

    anonymous = client.get(f"/places/{place_id}")
    assert b"/submissions/new" not in anonymous.data
    assert b"/edit" not in anonymous.data

    login(visitor)
    contributor = client.get(f"/places/{place_id}")
    assert f"/submissions/new?place_id={place_id}".encode() in contributor.data
    assert b"/edit" not in contributor.data

    login(curator)
    assert f"/places/{place_id}/edit".encode() in client.get(f"/places/{place_id}").data


def test_unknown_id_is_not_found(client):
    assert client.get("/places/2147483000").status_code == 404


def test_merged_place_redirects_to_its_target(client, conn, login):
    curator = make_user(conn, "curator")
    source_name, target_name = unique("Source"), unique("Target")
    source = approved_place(conn, curator, source_name)
    target = approved_place(conn, curator, target_name)
    merge_id = merge_places(conn, source, target, curator, note="Same cinema")

    redirect = client.get(f"/places/{source}")
    assert redirect.status_code == 302
    assert redirect.headers["Location"].endswith(f"/places/{target}?from={source}")

    login(curator)
    page = client.get(f"/places/{target}?from={source}")
    text = page.get_data(as_text=True)
    assert f"Place #{source} was merged into this record" in text
    assert "Records merged into this place" in text
    assert source_name in text
    assert "Same cinema" in text
    assert f"/merges/{merge_id}" in text


def test_merge_details_on_the_place_page_are_for_curators_and_admins(client, conn, login):
    curator_name = unique("curator")
    curator = make_user(conn, "curator", username=curator_name)
    admin = make_user(conn, "admin")
    contributor = make_user(conn, "contributor")
    source_name = unique("Source")
    source = approved_place(conn, curator, source_name)
    target = approved_place(conn, curator)
    merge_id = merge_places(conn, source, target, curator, note="Entered twice by mistake")

    def merged_section() -> tuple[str, str]:
        """The whole page and the part from the merged-records heading on."""
        text = client.get(f"/places/{target}").get_data(as_text=True)
        return text, text[text.index("Records merged into this place"):]

    for viewer in (None, contributor):
        if viewer is not None:
            login(viewer)
        text, section = merged_section()
        assert source_name in section
        assert f"#{source}" in section
        assert "Entered twice by mistake" not in text
        assert curator_name not in text
        assert "/merges/" not in text

    for viewer in (curator, admin):
        login(viewer)
        _, section = merged_section()
        assert "Entered twice by mistake" in section
        assert curator_name in section
        assert f'href="/merges/{merge_id}"' in section


def test_merge_notice_ignores_an_unrelated_from_value(client, conn):
    curator = make_user(conn, "curator")
    place_id = approved_place(conn, curator)

    assert b"was merged into this record" not in client.get(f"/places/{place_id}?from=1").data
    assert b"was merged into this record" not in client.get(f"/places/{place_id}?from=abc").data


def test_only_approved_submissions_are_shown(client, conn):
    curator = make_user(conn, "curator")
    writer = make_user(conn, "contributor")
    place_id = approved_place(conn, curator)
    shown, hidden = unique("Shown"), unique("Hidden")
    make_submission(conn, writer, [place_id], title=shown, body="Remembered the lobby",
                    reviewer_id=curator)
    make_submission(conn, writer, [place_id], title=hidden)

    text = client.get(f"/places/{place_id}").get_data(as_text=True)

    assert shown in text
    assert "Remembered the lobby" in text
    assert hidden not in text


def test_detail_values_of_the_type_are_shown(client, conn):
    curator = make_user(conn, "curator")
    admin = make_user(conn, "admin")
    type_id = make_place_type(conn, code=unique("cinema"))
    field = next(f for f in db.fetch_all("place_types/list_available_fields", conn=conn,
                                         place_type_id=type_id)
                 if f["column_name"] == "screen_count")
    db.fetch_one("place_types/add_detail_field", conn=conn, place_type_id=type_id,
                 field_id=field["field_id"], actor_id=admin)
    place_id = make_place(conn, unique("Cinema"), make_neighbourhood(conn), type_id,
                          reviewer_id=curator, exact=("1970-01-01", None))
    db.execute("place_types/set_place_detail", conn=conn, place_id=place_id,
               place_type_id=type_id, field_id=field["field_id"], value="7")

    text = client.get(f"/places/{place_id}").get_data(as_text=True)

    assert "Details" in text
    assert field["label"] in text
    assert re.search(rf"{re.escape(field['label'])}</dt>\s*<dd>\s*7\s*</dd>", text)
