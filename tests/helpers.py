"""Row factories for tests. Each takes the test's connection and returns an id.

Periods are given with the same keyword arguments everywhere:

    exact=("1970-01-01", "1985-01-01")     exact period, end exclusive
    exact=("1990-01-01", None)             exact start, still open
    start=("1980-01-01", "1989-12-31")     uncertain: earliest/latest start
    end=("2001-01-01", "2004-12-31")       uncertain: earliest/latest end
    ongoing=True                           uncertain start, known to be open
    (nothing)                              period unknown
"""
from __future__ import annotations

import itertools
import uuid
from contextlib import contextmanager

import pytest

_counter = itertools.count(1)
_run = uuid.uuid4().hex[:6]


def unique(prefix: str) -> str:
    """A name no other test, and no other test run in progress, uses."""
    return f"{prefix}_{_run}_{next(_counter)}"


@contextmanager
def rejected(conn, error):
    """Expect the database to raise `error`; the test transaction stays usable."""
    with pytest.raises(error) as caught:
        with conn.transaction():
            yield caught


def period(exact=None, start=(None, None), end=(None, None), ongoing=False) -> dict:
    if exact is not None:
        return {
            "is_exact": True, "valid_start": exact[0], "valid_end": exact[1],
            "start_earliest": None, "start_latest": None,
            "end_earliest": None, "end_latest": None,
            "is_ongoing": exact[1] is None,
        }
    return {
        "is_exact": False, "valid_start": None, "valid_end": None,
        "start_earliest": start[0], "start_latest": start[1],
        "end_earliest": end[0], "end_latest": end[1],
        "is_ongoing": ongoing,
    }


_PERIOD_COLUMNS = ("valid_period, start_earliest, start_latest, end_earliest, end_latest, is_ongoing")
_PERIOD_VALUES = (
    "CASE WHEN %(is_exact)s THEN daterange(%(valid_start)s::date, %(valid_end)s::date, '[)') END, "
    "%(start_earliest)s::date, %(start_latest)s::date, %(end_earliest)s::date, %(end_latest)s::date, "
    "%(is_ongoing)s"
)


def make_user(conn, role="contributor", username=None, is_active=True) -> int:
    username = username or unique(role)
    row = conn.execute(
        "INSERT INTO app_user (username, email, password_hash, role, is_active) "
        "VALUES (%s, %s, 'not-a-real-hash', %s, %s) RETURNING user_id",
        (username, f"{username}@example.org", role, is_active),
    ).fetchone()
    return row["user_id"]


def log_entries(conn, target_kind, target_id, action=None) -> list[dict]:
    """moderation_log rows about one target, oldest first; optionally of one action."""
    return conn.execute(
        "SELECT log_id, logged_at, actor_id, action, target_kind, target_id, note "
        "FROM moderation_log "
        "WHERE target_kind = %s AND target_id = %s AND (%s::text IS NULL OR action = %s) "
        "ORDER BY log_id",
        (target_kind, target_id, action, action),
    ).fetchall()


def make_neighbourhood(conn, name=None, district="Test district") -> int:
    row = conn.execute(
        "INSERT INTO neighbourhood (district, name) VALUES (%s, %s) RETURNING neighbourhood_id",
        (district, name or unique("Neighbourhood")),
    ).fetchone()
    return row["neighbourhood_id"]


def make_place_type(conn, code=None, name=None) -> int:
    code = code or unique("type")
    row = conn.execute(
        "INSERT INTO place_type (code, name) VALUES (%s, %s) RETURNING place_type_id",
        (code, name or code.replace("_", " ").title()),
    ).fetchone()
    return row["place_type_id"]


def make_bare_place(conn, created_by=None, description=None, **period_args) -> int:
    """A pending place with a lifetime and nothing else."""
    params = period(**period_args) | {"created_by": created_by, "description": description}
    row = conn.execute(
        f"INSERT INTO place (created_by, description, {_PERIOD_COLUMNS}) "
        f"VALUES (%(created_by)s, %(description)s, {_PERIOD_VALUES}) RETURNING place_id",
        params,
    ).fetchone()
    return row["place_id"]


def add_name(conn, place_id, name, is_primary=True, **period_args) -> int:
    params = period(**period_args) | {"place_id": place_id, "name": name, "is_primary": is_primary}
    row = conn.execute(
        f"INSERT INTO place_name (place_id, name, is_primary, {_PERIOD_COLUMNS}) "
        f"VALUES (%(place_id)s, %(name)s, %(is_primary)s, {_PERIOD_VALUES}) RETURNING place_name_id",
        params,
    ).fetchone()
    return row["place_name_id"]


def add_address(conn, place_id, neighbourhood_id, latitude=39.9208, longitude=32.8541,
                address_text=None, **period_args) -> int:
    params = period(**period_args) | {
        "place_id": place_id, "neighbourhood_id": neighbourhood_id,
        "latitude": latitude, "longitude": longitude, "address_text": address_text,
    }
    row = conn.execute(
        f"INSERT INTO place_address (place_id, neighbourhood_id, latitude, longitude, address_text, "
        f"{_PERIOD_COLUMNS}) VALUES (%(place_id)s, %(neighbourhood_id)s, %(latitude)s, %(longitude)s, "
        f"%(address_text)s, {_PERIOD_VALUES}) RETURNING place_address_id",
        params,
    ).fetchone()
    return row["place_address_id"]


def add_type(conn, place_id, place_type_id, **period_args) -> int:
    params = period(**period_args) | {"place_id": place_id, "place_type_id": place_type_id}
    row = conn.execute(
        f"INSERT INTO place_type_assignment (place_id, place_type_id, {_PERIOD_COLUMNS}) "
        f"VALUES (%(place_id)s, %(place_type_id)s, {_PERIOD_VALUES}) RETURNING place_type_assignment_id",
        params,
    ).fetchone()
    return row["place_type_assignment_id"]


def review_place(conn, place_id, reviewer_id, decision="approved") -> None:
    conn.execute(
        "UPDATE place SET review_status = %s, reviewed_by = %s WHERE place_id = %s",
        (decision, reviewer_id, place_id),
    )


def make_place(conn, name, neighbourhood_id, place_type_id, latitude=39.9208, longitude=32.8541,
               reviewer_id=None, created_by=None, **period_args) -> int:
    """A place whose name, address and type all share the place's lifetime.

    With reviewer_id the place is approved (through the normal review
    transition, so the triggers run); without it the place stays pending.
    """
    place_id = make_bare_place(conn, created_by=created_by, **period_args)
    add_name(conn, place_id, name, **period_args)
    add_address(conn, place_id, neighbourhood_id, latitude, longitude, **period_args)
    add_type(conn, place_id, place_type_id, **period_args)
    if reviewer_id is not None:
        review_place(conn, place_id, reviewer_id)
    return place_id


def make_submission(conn, submitted_by, place_ids=(), kind="memory", title=None,
                    body="Remembered text.", reviewer_id=None, decision="approved") -> int:
    row = conn.execute(
        "INSERT INTO submission (submitted_by, kind, title, body) VALUES (%s, %s, %s, %s) "
        "RETURNING submission_id",
        (submitted_by, kind, title or unique("Submission"), body),
    ).fetchone()
    submission_id = row["submission_id"]
    for place_id in place_ids:
        conn.execute(
            "INSERT INTO submission_place (submission_id, place_id) VALUES (%s, %s)",
            (submission_id, place_id),
        )
    if reviewer_id is not None:
        conn.execute(
            "UPDATE submission SET status = %s, reviewed_by = %s WHERE submission_id = %s",
            (decision, reviewer_id, submission_id),
        )
    return submission_id


def review_submission(conn, submission_id, reviewer_id, decision="approved", note=None) -> None:
    """Decide a pending submission through the normal review transition, with a note."""
    conn.execute(
        "UPDATE submission SET status = %s, reviewed_by = %s, review_note = %s "
        "WHERE submission_id = %s",
        (decision, reviewer_id, note, submission_id),
    )


def merge_places(conn, source_id, target_id, actor_id, note=None) -> int:
    """Merge source into target with the database function; returns the merge_id."""
    row = conn.execute(
        "SELECT merge_places(%s, %s, %s, %s) AS merge_id",
        (source_id, target_id, actor_id, note),
    ).fetchone()
    return row["merge_id"]
