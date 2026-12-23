"""Query tests for admin maintenance (app/sql/admin/): moderation log partitions
and the admin-managed indexes.

The tests create, detach and archive real partitions and create and drop real
indexes. DDL is transactional in PostgreSQL, so the rollback at the end of each
test undoes all of it. A partition test uses a year that has no partition or
archive yet, so it does not depend on which years exist; an index test first
brings the index into the state it starts from, inside its own transaction.
"""
from __future__ import annotations

from datetime import datetime
from zoneinfo import ZoneInfo

import psycopg.errors as pg
import pytest

from app import db
from tests.helpers import make_user, rejected

ISTANBUL = ZoneInfo("Europe/Istanbul")
LOG_COLUMNS = ["log_id", "logged_at", "actor_username", "action", "target_kind", "target_id",
               "note"]
INDEX_CODES = ["place_name_trgm", "place_address_neighbourhood", "place_possible_period",
               "submission_status"]


# --- helpers -----------------------------------------------------------------------

def partitions(conn) -> dict[int, dict]:
    return {r["log_year"]: r for r in db.fetch_all("admin/list_partitions", conn=conn)}


def free_past_year(conn) -> int:
    """A past year with neither a partition nor an archive."""
    taken = partitions(conn)
    return next(y for y in range(2000, 2025) if y not in taken)


def add_log_entry(conn, logged_at, actor_id=None, note=None) -> int:
    """A moderation_log row with an explicit time, so it lands in a chosen year."""
    row = conn.execute(
        "INSERT INTO moderation_log (logged_at, actor_id, action, target_kind, note) "
        "VALUES (%s, %s, 'role_changed', 'user', %s) RETURNING log_id",
        (logged_at, actor_id, note),
    ).fetchone()
    return row["log_id"]


def mid_year(year) -> datetime:
    return datetime(year, 6, 15, 12, 0, tzinfo=ISTANBUL)


def create_partition(conn, year, actor_id):
    return db.fetch_one("admin/create_partition", conn=conn, year=year, actor_id=actor_id)


def detach_partition(conn, year, actor_id):
    return db.fetch_one("admin/detach_partition", conn=conn, year=year, actor_id=actor_id)


def current_year() -> int:
    return datetime.now(ISTANBUL).year


def indexes(conn) -> dict[str, dict]:
    return {r["index_code"]: r for r in db.fetch_all("admin/list_indexes", conn=conn)}


def start_without_index(conn, code, admin_id) -> None:
    if indexes(conn)[code]["is_created"]:
        db.execute("admin/drop_index", conn=conn, index_code=code, actor_id=admin_id)


def start_with_index(conn, code, admin_id) -> None:
    if not indexes(conn)[code]["is_created"]:
        db.execute("admin/create_index", conn=conn, index_code=code, actor_id=admin_id)


# --- partitions ----------------------------------------------------------------------

def test_list_partitions_counts_rows_of_attached_years(conn):
    admin = make_user(conn, role="admin")
    year = free_past_year(conn)
    create_partition(conn, year, admin)
    assert partitions(conn)[year]["row_count"] == 0

    add_log_entry(conn, mid_year(year), admin)
    add_log_entry(conn, datetime(year, 1, 1, 0, 0, tzinfo=ISTANBUL), admin)
    row = partitions(conn)[year]
    assert row["state"] == "attached"
    assert row["table_name"] == f"moderation_log_{year}"
    assert row["detached_at"] is None
    assert row["row_count"] == 2


def test_list_partitions_counts_agree_with_the_log(conn):
    rows = db.fetch_all("admin/list_partitions", conn=conn)
    assert list(rows[0].keys()) == ["log_year", "table_name", "state", "detached_at", "row_count"]
    assert [r["log_year"] for r in rows] == sorted(r["log_year"] for r in rows)
    attached = [r for r in rows if r["state"] == "attached"]
    total = conn.execute("SELECT count(*) AS n FROM moderation_log").fetchone()["n"]
    assert sum(r["row_count"] for r in attached) == total


def next_partition_year(conn) -> int | None:
    return db.fetch_one("admin/next_partition_year", conn=conn)["next_year"]


def first_free_year(conn, start: int) -> int:
    """The first year from start up to 2100 with neither a partition nor an archive."""
    taken = partitions(conn)
    return next(y for y in range(start, 2101) if y not in taken)


def test_next_partition_year_is_the_first_free_year_from_the_current_one(conn):
    assert next_partition_year(conn) == first_free_year(conn, current_year())


def test_next_partition_year_is_created_empty(conn):
    admin = make_user(conn, role="admin")
    next_year = next_partition_year(conn)

    assert create_partition(conn, next_year, admin)["table_name"] == f"moderation_log_{next_year}"
    row = partitions(conn)[next_year]
    assert (row["state"], row["row_count"]) == ("attached", 0)
    assert next_partition_year(conn) == first_free_year(conn, next_year + 1)


def test_next_partition_year_fills_a_gap_before_later_years(conn):
    admin = make_user(conn, role="admin")
    gap = next_partition_year(conn)
    later = first_free_year(conn, gap + 2)
    create_partition(conn, later, admin)

    assert next_partition_year(conn) == gap


def test_next_partition_year_skips_an_archived_year(conn):
    # Only past years can be detached, so an archive row for a free year from
    # the current one on is written directly; next_partition_year only reads
    # moderation_log_partition and never opens the archive table itself.
    year = next_partition_year(conn)
    expected = first_free_year(conn, year + 1)
    conn.execute("INSERT INTO moderation_log_archive (log_year, table_name) VALUES (%s, %s)",
                 (year, f"moderation_log_archive_{year}"))

    assert next_partition_year(conn) == expected


def test_next_partition_year_is_null_when_no_year_is_free(conn):
    admin = make_user(conn, role="admin")
    taken = partitions(conn)
    for year in range(current_year(), 2101):
        if year not in taken:
            create_partition(conn, year, admin)

    assert next_partition_year(conn) is None


def test_creating_an_existing_partition_is_refused(conn):
    admin = make_user(conn, role="admin")
    existing = next(iter(partitions(conn)))
    with rejected(conn, pg.DuplicateTable):
        create_partition(conn, existing, admin)


def test_detaching_the_current_year_is_refused(conn):
    admin = make_user(conn, role="admin")
    year = current_year()
    if year not in partitions(conn):
        create_partition(conn, year, admin)
    with rejected(conn, pg.CheckViolation):
        detach_partition(conn, year, admin)
    assert partitions(conn)[year]["state"] == "attached"


def test_detaching_a_year_without_a_partition_is_refused(conn):
    admin = make_user(conn, role="admin")
    with rejected(conn, pg.UndefinedTable):
        detach_partition(conn, free_past_year(conn), admin)


def test_archived_year_is_readable_and_gone_from_the_live_log(conn):
    admin = make_user(conn, role="admin")
    year = free_past_year(conn)
    create_partition(conn, year, admin)
    later = add_log_entry(conn, mid_year(year), admin, note="later")
    earlier = add_log_entry(conn, datetime(year, 2, 1, 9, 0, tzinfo=ISTANBUL), None, note="earlier")
    live = db.fetch_all("admin/list_log", conn=conn, year=year, limit=None)
    assert [r["log_id"] for r in live] == [later, earlier]

    assert detach_partition(conn, year, admin)["archive_table"] == f"moderation_log_archive_{year}"

    archived = db.fetch_all("admin/read_archive", conn=conn, year=year, limit=None)
    assert list(archived[0].keys()) == LOG_COLUMNS
    assert [r["log_id"] for r in archived] == [earlier, later]
    assert archived[0]["actor_username"] is None
    assert archived[1]["note"] == "later"
    assert archived[1]["actor_username"] is not None
    assert db.fetch_all("admin/read_archive", conn=conn, year=year, limit=1)[0]["log_id"] == earlier

    assert db.fetch_all("admin/list_log", conn=conn, year=year, limit=None) == []
    all_live = {r["log_id"] for r in db.fetch_all("admin/list_log", conn=conn, year=None, limit=None)}
    assert not {earlier, later} & all_live

    row = partitions(conn)[year]
    assert row["state"] == "archived"
    assert row["table_name"] == f"moderation_log_archive_{year}"
    assert row["detached_at"] is not None
    assert row["row_count"] == 2


def test_reading_a_year_that_is_not_archived_is_refused(conn):
    attached = next(y for y, r in partitions(conn).items() if r["state"] == "attached")
    with rejected(conn, pg.UndefinedTable):
        db.fetch_all("admin/read_archive", conn=conn, year=attached, limit=None)


def test_list_log_filters_by_year_newest_first(conn):
    admin = make_user(conn, role="admin")
    year = free_past_year(conn)
    create_partition(conn, year, admin)
    last_moment = add_log_entry(conn, datetime(year, 12, 31, 23, 59, tzinfo=ISTANBUL), admin)
    first_moment = add_log_entry(conn, datetime(year, 1, 1, 0, 0, tzinfo=ISTANBUL), admin)

    rows = db.fetch_all("admin/list_log", conn=conn, year=year, limit=None)
    assert list(rows[0].keys()) == LOG_COLUMNS
    assert [r["log_id"] for r in rows] == [last_moment, first_moment]
    assert rows[0]["action"] == "role_changed"
    newest = db.fetch_all("admin/list_log", conn=conn, year=None, limit=3)
    assert len(newest) == 3
    assert [r["logged_at"] for r in newest] == sorted((r["logged_at"] for r in newest), reverse=True)


@pytest.mark.parametrize("role", ["contributor", "curator"])
def test_partition_actions_require_an_admin(conn, role):
    admin = make_user(conn, role="admin")
    user = make_user(conn, role=role)
    past = free_past_year(conn)
    with rejected(conn, pg.InsufficientPrivilege):
        create_partition(conn, past, user)
    create_partition(conn, past, admin)
    with rejected(conn, pg.InsufficientPrivilege):
        detach_partition(conn, past, user)
    assert partitions(conn)[past]["state"] == "attached"


# --- indexes -------------------------------------------------------------------------

def test_list_indexes_shows_every_managed_index(conn):
    rows = db.fetch_all("admin/list_indexes", conn=conn)
    assert list(rows[0].keys()) == ["index_code", "index_name", "table_name", "description",
                                    "is_created", "index_size_bytes", "index_size"]
    assert sorted(r["index_code"] for r in rows) == sorted(INDEX_CODES)
    for r in rows:
        assert (r["index_size"] is None) == (not r["is_created"])


@pytest.mark.parametrize("code", INDEX_CODES)
def test_create_then_drop_index(conn, code):
    admin = make_user(conn, role="admin")
    start_without_index(conn, code, admin)
    assert indexes(conn)[code]["index_size_bytes"] is None

    db.execute("admin/create_index", conn=conn, index_code=code, actor_id=admin)
    row = indexes(conn)[code]
    assert row["is_created"] is True
    assert row["index_size_bytes"] > 0
    assert row["index_size"].endswith("kB") or row["index_size"].endswith("bytes")

    db.execute("admin/drop_index", conn=conn, index_code=code, actor_id=admin)
    row = indexes(conn)[code]
    assert (row["is_created"], row["index_size"]) == (False, None)
    actions = conn.execute(
        "SELECT action FROM moderation_log WHERE note = %s AND actor_id = %s ORDER BY log_id",
        (code, admin),
    ).fetchall()
    # start_without_index logs its own drop when the index already existed.
    assert [a["action"] for a in actions][-2:] == ["index_created", "index_dropped"]


def test_creating_an_existing_index_is_refused(conn):
    admin = make_user(conn, role="admin")
    start_with_index(conn, "submission_status", admin)
    with rejected(conn, pg.DuplicateObject):
        db.execute("admin/create_index", conn=conn, index_code="submission_status", actor_id=admin)


def test_dropping_an_absent_index_is_refused(conn):
    admin = make_user(conn, role="admin")
    start_without_index(conn, "submission_status", admin)
    with rejected(conn, pg.ObjectNotInPrerequisiteState):
        db.execute("admin/drop_index", conn=conn, index_code="submission_status", actor_id=admin)


@pytest.mark.parametrize("query", ["admin/create_index", "admin/drop_index"])
def test_unknown_index_code_is_refused(conn, query):
    admin = make_user(conn, role="admin")
    with rejected(conn, pg.UndefinedObject):
        db.execute(query, conn=conn, index_code="place_description", actor_id=admin)


@pytest.mark.parametrize("role", ["contributor", "curator"])
def test_index_actions_require_an_admin(conn, role):
    user = make_user(conn, role=role)
    with rejected(conn, pg.InsufficientPrivilege):
        db.execute("admin/create_index", conn=conn, index_code="submission_status", actor_id=user)
    with rejected(conn, pg.InsufficientPrivilege):
        db.execute("admin/drop_index", conn=conn, index_code="submission_status", actor_id=user)


# --- demonstration plans -------------------------------------------------------------

TABLE_OF = {"place_name_trgm": "place_name", "place_address_neighbourhood": "place_address",
            "place_possible_period": "place", "submission_status": "submission"}


@pytest.mark.parametrize("code", INDEX_CODES)
def test_explain_returns_plan_lines(conn, code):
    rows = db.fetch_all(f"admin/explain_{code}", conn=conn)
    assert rows and list(rows[0].keys()) == ["QUERY PLAN"]
    assert any(f" on {TABLE_OF[code]}" in r["QUERY PLAN"] for r in rows)


def seqscan_setting(conn) -> str:
    return conn.execute("SHOW enable_seqscan").fetchone()["enable_seqscan"]


def plan_text(conn, code) -> str:
    return "\n".join(r["QUERY PLAN"] for r in db.fetch_all(f"admin/explain_{code}", conn=conn))


def test_discourage_sequential_scans_returns_off(conn):
    row = db.fetch_one("admin/discourage_sequential_scans", conn=conn)
    assert row == {"setting": "off"}
    assert seqscan_setting(conn) == "off"


def test_discouraging_sequential_scans_ends_with_the_transaction():
    """On its own connection, so that the transaction really ends (on the test
    connection a savepoint would end, but a local setting lasts until the
    outer transaction does)."""
    connection = db.connect()
    try:
        assert seqscan_setting(connection) == "on"
        connection.rollback()
        with connection.transaction():
            db.fetch_one("admin/discourage_sequential_scans", conn=connection)
            assert seqscan_setting(connection) == "off"
        assert seqscan_setting(connection) == "on"
    finally:
        connection.rollback()
        connection.close()


@pytest.mark.parametrize("code", INDEX_CODES)
def test_explain_with_sequential_scans_discouraged_shows_the_index(conn, code):
    """At seed size the planner rightly prefers a sequential scan whether or not
    the index exists. With sequential scans discouraged, the plan uses the index
    when it exists and still scans the table when it does not."""
    admin = make_user(conn, role="admin")
    index_name = indexes(conn)[code]["index_name"]
    db.fetch_one("admin/discourage_sequential_scans", conn=conn)

    start_without_index(conn, code, admin)
    without = plan_text(conn, code)
    assert index_name not in without
    assert f"Seq Scan on {TABLE_OF[code]}" in without

    db.execute("admin/create_index", conn=conn, index_code=code, actor_id=admin)
    built_in_this_transaction = conn.execute(
        "SELECT indcheckxmin FROM pg_index WHERE indexrelid = to_regclass(%s)", (index_name,)
    ).fetchone()["indcheckxmin"]
    if built_in_this_transaction:
        pytest.skip("index is not yet visible to the transaction that built it")
    assert index_name in plan_text(conn, code)
