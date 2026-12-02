"""Log partition and index maintenance pages, through the Flask routes."""
from __future__ import annotations

from datetime import datetime

import pytest

from helpers import make_user
from test_admin import (add_log_entry, current_year, free_past_year, indexes, mid_year,
                        partitions, start_with_index, start_without_index)

PAGES = ["/admin/partitions", "/admin/indexes"]


def admin_client(conn, login):
    admin = make_user(conn, role="admin")
    login(admin)
    return admin


@pytest.mark.parametrize("path", PAGES)
def test_pages_render_for_an_admin(client, conn, login, path):
    admin_client(conn, login)
    assert client.get(path).status_code == 200


@pytest.mark.parametrize("path", PAGES + ["/admin/partitions/2020/archive"])
def test_pages_are_closed_to_other_roles(client, conn, login, path):
    assert client.get(path).status_code == 302
    for role in ("contributor", "curator"):
        login(make_user(conn, role=role))
        assert client.get(path).status_code == 403


def test_creating_a_partition_adds_it(client, conn, login):
    admin_client(conn, login)
    year = free_past_year(conn)
    response = client.post("/admin/partitions", data={"year": year}, follow_redirects=True)
    assert f"moderation_log_{year}".encode() in response.data
    assert partitions(conn)[year]["state"] == "attached"


def test_creating_the_same_partition_again_shows_the_database_message(client, conn, login):
    admin_client(conn, login)
    existing = next(iter(partitions(conn)))
    response = client.post("/admin/partitions", data={"year": existing}, follow_redirects=True)
    assert b"already exists" in response.data
    assert f'value="{existing}"'.encode() in response.data


def test_a_year_that_is_not_a_number_is_refused_before_the_database(client, conn, login):
    admin_client(conn, login)
    response = client.post("/admin/partitions", data={"year": "next"}, follow_redirects=True)
    assert b"whole number" in response.data


def test_detaching_a_past_year_archives_it(client, conn, login):
    admin = admin_client(conn, login)
    year = free_past_year(conn)
    client.post("/admin/partitions", data={"year": year})
    add_log_entry(conn, mid_year(year), admin, note="kept in the archive")

    response = client.post(f"/admin/partitions/{year}/detach", follow_redirects=True)
    assert f"moderation_log_archive_{year}".encode() in response.data
    assert partitions(conn)[year]["state"] == "archived"

    archive = client.get(f"/admin/partitions/{year}/archive")
    assert archive.status_code == 200
    assert b"kept in the archive" in archive.data


def test_detaching_the_current_year_shows_the_refusal(client, conn, login):
    admin_client(conn, login)
    year = current_year()
    if year not in partitions(conn):
        client.post("/admin/partitions", data={"year": year})
    response = client.post(f"/admin/partitions/{year}/detach", follow_redirects=True)
    assert b"Only past years can be archived" in response.data
    assert partitions(conn)[year]["state"] == "attached"


def test_detaching_a_year_without_a_partition_shows_the_database_message(client, conn, login):
    admin_client(conn, login)
    year = free_past_year(conn)
    response = client.post(f"/admin/partitions/{year}/detach", follow_redirects=True)
    assert f"There is no attached partition for {year}".encode() in response.data
    assert year not in partitions(conn)


def test_archive_of_a_year_that_is_not_archived_is_not_found(client, conn, login):
    admin_client(conn, login)
    attached = next(y for y, r in partitions(conn).items() if r["state"] == "attached")
    assert client.get(f"/admin/partitions/{attached}/archive").status_code == 404
    assert client.get(f"/admin/partitions/{free_past_year(conn)}/archive").status_code == 404


def test_live_log_filters_by_year(client, conn, login):
    admin = admin_client(conn, login)
    year = free_past_year(conn)
    client.post("/admin/partitions", data={"year": year})
    add_log_entry(conn, mid_year(year), admin, note="inside the filter")
    add_log_entry(conn, datetime.now().astimezone(), admin, note="outside the filter")

    page = client.get(f"/admin/partitions?year={year}").data
    assert b"inside the filter" in page
    assert b"outside the filter" not in page


def test_log_filter_with_a_non_integer_year_shows_a_message(client, conn, login):
    admin_client(conn, login)
    response = client.get("/admin/partitions?year=abc")
    assert response.status_code == 200
    assert b"whole number" in response.data


def plan_after(page: bytes, heading: bytes) -> str:
    return page.split(heading, 1)[1].split(b"</pre>", 1)[0].decode()


def test_created_index_is_named_by_the_discouraged_plan(client, conn, login):
    admin = admin_client(conn, login)
    start_without_index(conn, "submission_status", admin)
    name = indexes(conn)["submission_status"]["index_name"]
    page = client.get("/admin/indexes").data
    assert name not in plan_after(page.split(b"Query plan: " + name.encode(), 1)[1],
                                  b"With sequential scans discouraged")

    client.post("/admin/indexes/submission_status/create")
    assert indexes(conn)["submission_status"]["is_created"]
    flagged = conn.execute("SELECT indcheckxmin FROM pg_index WHERE indexrelid = to_regclass(%s)",
                           (name,)).fetchone()["indcheckxmin"]
    if flagged:
        pytest.skip("index is not yet visible to the transaction that built it")
    page = client.get("/admin/indexes").data
    section = page.split(b"Query plan: " + name.encode(), 1)[1]
    assert name in plan_after(section, b"With sequential scans discouraged")
    assert b"not created" not in page.split(b"submission</td>", 1)[1].split(b"</tr>", 1)[0]

    client.post("/admin/indexes/submission_status/drop")
    assert not indexes(conn)["submission_status"]["is_created"]
    section = client.get("/admin/indexes").data.split(b"Query plan: " + name.encode(), 1)[1]
    assert name not in plan_after(section, b"With sequential scans discouraged")


def test_creating_an_existing_index_shows_the_database_message(client, conn, login):
    admin = admin_client(conn, login)
    start_with_index(conn, "submission_status", admin)
    response = client.post("/admin/indexes/submission_status/create", follow_redirects=True)
    assert b"already exists" in response.data


def test_unknown_index_code_shows_the_database_message(client, conn, login):
    admin_client(conn, login)
    response = client.post("/admin/indexes/place_description/create", follow_redirects=True)
    assert b"Unknown index code &#34;place_description&#34;" in response.data


def test_unknown_index_action_is_not_found(client, conn, login):
    admin_client(conn, login)
    assert client.post("/admin/indexes/submission_status/rebuild").status_code == 404
