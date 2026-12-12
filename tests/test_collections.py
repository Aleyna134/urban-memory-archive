"""Query tests for collections and the predefined report views (app/sql/collections/).

Every test builds the users, places and collections it needs. The report view
tests publish, refresh and drop real materialized views; DDL is transactional in
PostgreSQL, so the rollback at the end of each test undoes it. A report view may
already be published in the database the tests run against, so each test first
brings the view into the state it starts from, inside its own transaction.
"""
from __future__ import annotations

import psycopg.errors as pg

from app import db
from tests.helpers import (
    log_entries,
    make_neighbourhood,
    make_place,
    make_place_type,
    make_user,
    merge_places,
    rejected,
    review_place,
    unique,
)

COLLECTION_COLUMNS = ["collection_id", "title", "description", "is_published", "published_at",
                      "created_at", "created_by", "creator_username"]
PLACE_COLUMNS = ["place_id", "name", "place_type_id", "place_type", "place_type_code",
                 "neighbourhood_id", "district",
                 "neighbourhood", "review_status", "note", "added_at", "added_by_username",
                 "valid_period", "start_earliest", "start_latest", "end_earliest", "end_latest",
                 "is_ongoing"]


# --- helpers -----------------------------------------------------------------------

def new_collection(conn, created_by, title=None, description=None) -> int:
    row = db.fetch_one("collections/insert_collection", conn=conn,
                       title=title or unique("Collection"), description=description,
                       created_by=created_by)
    return row["collection_id"]


def add_place(conn, collection_id, place_id, added_by, note=None) -> None:
    db.execute("collections/add_place", conn=conn, collection_id=collection_id,
               place_id=place_id, note=note, added_by=added_by)


def set_published(conn, collection_id, is_published, actor_id):
    return db.fetch_one("collections/set_published", conn=conn, collection_id=collection_id,
                        is_published=is_published, actor_id=actor_id)


def get_collection(conn, collection_id):
    return db.fetch_one("collections/get_collection", conn=conn, collection_id=collection_id)


def collection_places(conn, collection_id, public_only):
    return db.fetch_all("collections/list_collection_places", conn=conn,
                        collection_id=collection_id, public_only=public_only)


def a_place(conn, name=None, reviewer_id=None) -> int:
    """A place with an exact, ended lifetime; approved when reviewer_id is given."""
    return make_place(conn, name or unique("Place"), make_neighbourhood(conn),
                      make_place_type(conn), reviewer_id=reviewer_id,
                      exact=("1960-01-01", "1990-01-01"))


def report_view(conn, view_code) -> dict:
    rows = db.fetch_all("collections/list_report_views", conn=conn)
    return next(r for r in rows if r["view_code"] == view_code)


def read_view(conn, view_code) -> list[dict]:
    return [r["row"] for r in db.fetch_all("collections/read_report_view", conn=conn,
                                           view_code=view_code)]


def start_unpublished(conn, view_code, admin_id) -> None:
    if report_view(conn, view_code)["is_published"]:
        db.execute("collections/drop_report_view", conn=conn, view_code=view_code, actor_id=admin_id)


def start_published(conn, view_code, admin_id) -> None:
    if not report_view(conn, view_code)["is_published"]:
        db.execute("collections/publish_report_view", conn=conn, view_code=view_code,
                   actor_id=admin_id)


def cinema_type(conn) -> int:
    """The type the closed_cinemas view selects on (code 'cinema')."""
    rows = db.fetch_all("core/list_place_types", conn=conn, include_inactive=True)
    found = [r["place_type_id"] for r in rows if r["code"] == "cinema"]
    return found[0] if found else make_place_type(conn, code="cinema", name="Cinema")


# --- creating and editing ----------------------------------------------------------

def test_insert_collection_creates_an_unpublished_collection(conn):
    curator = make_user(conn, "curator")
    title = unique("Old cinemas of Ulus")
    collection_id = new_collection(conn, curator, title=title, description="  Screens long gone.  ")

    row = get_collection(conn, collection_id)
    assert list(row) == COLLECTION_COLUMNS
    assert row["title"] == title
    assert row["description"] == "Screens long gone."
    assert row["is_published"] is False
    assert row["published_at"] is None
    assert row["created_by"] == curator


def test_insert_collection_by_a_contributor_or_inactive_curator_writes_nothing(conn):
    contributor = make_user(conn, "contributor")
    former = make_user(conn, "curator", is_active=False)
    title = unique("Not allowed")

    for creator in (contributor, former, -1):
        assert db.fetch_one("collections/insert_collection", conn=conn, title=title,
                            description=None, created_by=creator) is None
    assert [r for r in db.fetch_all("collections/list_all", conn=conn) if r["title"] == title] == []


def test_insert_collection_by_an_admin_is_allowed(conn):
    admin = make_user(conn, "admin")
    assert get_collection(conn, new_collection(conn, admin))["created_by"] == admin


def test_blank_title_is_refused(conn):
    curator = make_user(conn, "curator")
    with rejected(conn, pg.CheckViolation):
        new_collection(conn, curator, title="   ")


def test_update_collection_changes_title_and_clears_blank_description(conn):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator, description="First text")
    new_title = unique("Renamed")

    count = db.execute("collections/update_collection", conn=conn, collection_id=collection_id,
                       title=new_title, description="  ")

    assert count == 1
    row = get_collection(conn, collection_id)
    assert row["title"] == new_title
    assert row["description"] is None


def test_update_collection_to_blank_title_is_refused(conn):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)
    with rejected(conn, pg.CheckViolation):
        db.execute("collections/update_collection", conn=conn, collection_id=collection_id,
                   title="", description=None)


def test_get_collection_of_unknown_id_returns_nothing(conn):
    assert get_collection(conn, -1) is None


# --- places in a collection ----------------------------------------------------------

def test_add_place_counts_one_row_for_a_curator(conn):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)
    place_id = a_place(conn)

    assert db.execute("collections/add_place", conn=conn, collection_id=collection_id,
                      place_id=place_id, note=None, added_by=curator) == 1
    assert [r["place_id"] for r in collection_places(conn, collection_id, public_only=False)] \
        == [place_id]


def test_add_place_by_a_contributor_or_inactive_curator_writes_nothing(conn):
    curator = make_user(conn, "curator")
    contributor = make_user(conn, "contributor")
    former = make_user(conn, "curator", is_active=False)
    collection_id = new_collection(conn, curator)
    place_id = a_place(conn)

    for adder in (contributor, former):
        assert db.execute("collections/add_place", conn=conn, collection_id=collection_id,
                          place_id=place_id, note="no", added_by=adder) == 0
    assert collection_places(conn, collection_id, public_only=False) == []


def test_a_place_cannot_be_added_twice(conn):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)
    place_id = a_place(conn)
    add_place(conn, collection_id, place_id, curator)

    with rejected(conn, pg.UniqueViolation):
        add_place(conn, collection_id, place_id, curator, note="again")


def test_a_merged_place_cannot_be_added(conn):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)
    source = a_place(conn)
    target = a_place(conn)
    merge_places(conn, source, target, curator)

    with rejected(conn, pg.CheckViolation):
        add_place(conn, collection_id, source, curator)


def test_list_collection_places_public_only_shows_only_approved_places(conn):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)
    type_code = unique("type")
    approved = make_place(conn, unique("B approved"), make_neighbourhood(conn),
                          make_place_type(conn, code=type_code), reviewer_id=curator,
                          exact=("1960-01-01", "1990-01-01"))
    pending = a_place(conn, name=unique("A pending"))
    add_place(conn, collection_id, approved, curator, note="  Seen on the old map.  ")
    add_place(conn, collection_id, pending, curator)

    public_rows = collection_places(conn, collection_id, public_only=True)
    curator_rows = collection_places(conn, collection_id, public_only=False)

    assert [r["place_id"] for r in public_rows] == [approved]
    assert list(public_rows[0]) == PLACE_COLUMNS
    assert public_rows[0]["note"] == "Seen on the old map."
    assert public_rows[0]["review_status"] == "approved"
    assert public_rows[0]["place_type_code"] == type_code
    assert public_rows[0]["added_by_username"] is not None
    assert public_rows[0]["valid_period"].lower.isoformat() == "1960-01-01"
    # the curator sees both, ordered by name ("A pending" before "B approved")
    assert [r["place_id"] for r in curator_rows] == [pending, approved]
    assert curator_rows[0]["review_status"] == "pending"
    assert curator_rows[0]["note"] is None


def test_a_place_keeps_its_collection_through_a_merge(conn):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)
    source = a_place(conn)
    target = a_place(conn)
    add_place(conn, collection_id, source, curator, note="From the source")
    merge_places(conn, source, target, curator)

    rows = collection_places(conn, collection_id, public_only=False)
    assert [(r["place_id"], r["note"]) for r in rows] == [(target, "From the source")]


def test_update_place_note_and_remove_place(conn):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)
    place_id = a_place(conn)
    add_place(conn, collection_id, place_id, curator, note="first")

    assert db.execute("collections/update_place_note", conn=conn, collection_id=collection_id,
                      place_id=place_id, note="second") == 1
    assert collection_places(conn, collection_id, public_only=False)[0]["note"] == "second"

    assert db.execute("collections/remove_place", conn=conn, collection_id=collection_id,
                      place_id=place_id) == 1
    assert collection_places(conn, collection_id, public_only=False) == []
    assert db.execute("collections/remove_place", conn=conn, collection_id=collection_id,
                      place_id=place_id) == 0


# --- publishing ----------------------------------------------------------------------

def test_set_published_logs_once_and_a_repeat_changes_nothing(conn):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)

    row = set_published(conn, collection_id, True, curator)
    assert list(row) == ["collection_id", "title", "is_published", "published_at"]
    assert row["is_published"] is True
    assert row["published_at"] is not None

    assert set_published(conn, collection_id, True, curator) is None
    entries = log_entries(conn, "collection", collection_id)
    assert [(e["action"], e["actor_id"]) for e in entries] == [("collection_published", curator)]
    assert get_collection(conn, collection_id)["published_at"] == row["published_at"]


def test_unpublishing_clears_published_at_and_is_logged(conn):
    curator = make_user(conn, "curator")
    admin = make_user(conn, "admin")
    collection_id = new_collection(conn, curator)
    set_published(conn, collection_id, True, curator)

    row = set_published(conn, collection_id, False, admin)

    assert row["is_published"] is False
    assert row["published_at"] is None
    assert set_published(conn, collection_id, False, admin) is None
    actions = [e["action"] for e in log_entries(conn, "collection", collection_id)]
    assert actions == ["collection_published", "collection_unpublished"]


def test_a_contributor_cannot_publish(conn):
    curator = make_user(conn, "curator")
    contributor = make_user(conn, "contributor")
    collection_id = new_collection(conn, curator)

    assert set_published(conn, collection_id, True, contributor) is None
    assert get_collection(conn, collection_id)["is_published"] is False
    assert log_entries(conn, "collection", collection_id) == []


def test_an_inactive_curator_cannot_publish(conn):
    curator = make_user(conn, "curator")
    former = make_user(conn, "curator", is_active=False)
    collection_id = new_collection(conn, curator)

    assert set_published(conn, collection_id, True, former) is None
    assert log_entries(conn, "collection", collection_id) == []


def test_list_published_counts_only_public_places(conn):
    curator = make_user(conn, "curator")
    published = new_collection(conn, curator)
    hidden = new_collection(conn, curator)
    approved = a_place(conn, reviewer_id=curator)
    pending = a_place(conn)
    rejected_place = a_place(conn)
    for place_id in (approved, pending, rejected_place):
        add_place(conn, published, place_id, curator)
    review_place(conn, rejected_place, curator, decision="rejected")
    set_published(conn, published, True, curator)

    rows = {r["collection_id"]: r for r in db.fetch_all("collections/list_published", conn=conn)}

    assert hidden not in rows
    assert list(rows[published]) == ["collection_id", "title", "description", "published_at",
                                     "creator_username", "public_place_count"]
    assert rows[published]["public_place_count"] == 1


def test_list_all_shows_every_collection_with_both_counts(conn):
    curator = make_user(conn, "curator")
    published = new_collection(conn, curator)
    draft = new_collection(conn, curator)
    add_place(conn, published, a_place(conn, reviewer_id=curator), curator)
    add_place(conn, published, a_place(conn), curator)
    set_published(conn, published, True, curator)

    rows = {r["collection_id"]: r for r in db.fetch_all("collections/list_all", conn=conn)}

    assert list(rows[draft]) == ["collection_id", "title", "description", "is_published",
                                 "published_at", "created_at", "creator_username",
                                 "place_count", "public_place_count"]
    assert (rows[published]["is_published"], rows[published]["place_count"],
            rows[published]["public_place_count"]) == (True, 2, 1)
    assert (rows[draft]["is_published"], rows[draft]["place_count"],
            rows[draft]["public_place_count"]) == (False, 0, 0)


# --- report views --------------------------------------------------------------------

def test_list_report_views_columns(conn):
    rows = db.fetch_all("collections/list_report_views", conn=conn)
    assert list(rows[0]) == ["view_code", "view_name", "title", "is_published", "last_refreshed_at"]
    assert {"closed_cinemas", "type_trend"} <= {r["view_code"] for r in rows}


def test_an_unpublished_view_is_not_readable(conn):
    admin = make_user(conn, "admin")
    start_unpublished(conn, "type_trend", admin)

    with rejected(conn, pg.ObjectNotInPrerequisiteState):
        read_view(conn, "type_trend")


def test_a_non_admin_cannot_publish(conn):
    curator = make_user(conn, "curator")
    with rejected(conn, pg.InsufficientPrivilege):
        db.execute("collections/publish_report_view", conn=conn, view_code="type_trend",
                   actor_id=curator)


def test_publishing_twice_is_refused(conn):
    admin = make_user(conn, "admin")
    start_published(conn, "closed_cinemas", admin)

    with rejected(conn, pg.DuplicateObject):
        db.execute("collections/publish_report_view", conn=conn, view_code="closed_cinemas",
                   actor_id=admin)


def test_published_view_rows_keep_the_view_column_order(conn):
    admin = make_user(conn, "admin")
    make_place(conn, unique("Sinema"), make_neighbourhood(conn), cinema_type(conn),
               reviewer_id=admin, exact=("1960-01-01", "1995-01-01"))
    start_unpublished(conn, "closed_cinemas", admin)

    db.execute("collections/publish_report_view", conn=conn, view_code="closed_cinemas",
               actor_id=admin)
    rows = read_view(conn, "closed_cinemas")

    view_columns = [r["attname"] for r in conn.execute(
        "SELECT attname FROM pg_attribute "
        "WHERE attrelid = 'mv_closed_cinemas'::regclass AND attnum > 0 AND NOT attisdropped "
        "ORDER BY attnum").fetchall()]
    assert view_columns == ["place_id", "name", "district", "neighbourhood",
                            "cinema_from", "cinema_until"]
    assert rows
    assert all(list(row) == view_columns for row in rows)
    status = report_view(conn, "closed_cinemas")
    assert status["is_published"] is True
    assert status["last_refreshed_at"] is not None


def test_view_changes_only_after_refresh(conn):
    admin = make_user(conn, "admin")
    name = unique("Yeni Sinema")
    cinema = make_place(conn, name, make_neighbourhood(conn, district="Çankaya"), cinema_type(conn),
                        exact=("1960-01-01", "1995-01-01"))
    start_unpublished(conn, "closed_cinemas", admin)
    db.execute("collections/publish_report_view", conn=conn, view_code="closed_cinemas",
               actor_id=admin)

    def rows_for_cinema():
        return [r for r in read_view(conn, "closed_cinemas") if r["place_id"] == cinema]

    assert rows_for_cinema() == []

    review_place(conn, cinema, admin)
    assert rows_for_cinema() == []

    db.execute("collections/refresh_report_view", conn=conn, view_code="closed_cinemas",
               actor_id=admin)
    [row] = rows_for_cinema()
    assert row["name"] == name
    assert row["district"] == "Çankaya"
    assert (row["cinema_from"], row["cinema_until"]) == ("1960-01-01", "1995-01-01")


def test_a_dropped_view_is_no_longer_readable(conn):
    admin = make_user(conn, "admin")
    start_published(conn, "closed_cinemas", admin)

    db.execute("collections/drop_report_view", conn=conn, view_code="closed_cinemas",
               actor_id=admin)

    status = report_view(conn, "closed_cinemas")
    assert (status["is_published"], status["last_refreshed_at"]) == (False, None)
    with rejected(conn, pg.ObjectNotInPrerequisiteState):
        read_view(conn, "closed_cinemas")


def test_refreshing_an_unpublished_view_is_refused(conn):
    admin = make_user(conn, "admin")
    start_unpublished(conn, "type_trend", admin)

    with rejected(conn, pg.ObjectNotInPrerequisiteState):
        db.execute("collections/refresh_report_view", conn=conn, view_code="type_trend",
                   actor_id=admin)


def test_a_rejected_place_cannot_be_added(conn):
    curator = make_user(conn, "curator")
    collection_id = new_collection(conn, curator)
    place_id = a_place(conn)
    review_place(conn, place_id, curator, decision="rejected")

    with rejected(conn, pg.CheckViolation):
        add_place(conn, collection_id, place_id, curator)
