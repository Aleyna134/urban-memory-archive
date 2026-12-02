"""Database access helpers (psycopg 3, no ORM).

Blueprints call these with a query name from app/sql/ and keyword parameters:

    rows = db.fetch_all("search/search_places", name_query="sinema", year=1985)

For several statements that must succeed or fail together, share a connection:

    with db.transaction() as conn:
        db.execute("merge/merge_places", conn=conn, source=1, target=2, actor=7)
"""
from __future__ import annotations

import os
from contextlib import contextmanager
from typing import Any, Iterator

import psycopg
from psycopg.rows import dict_row

from .queries import sql


def connect() -> psycopg.Connection:
    return psycopg.connect(os.environ["DATABASE_URL"], row_factory=dict_row)


@contextmanager
def transaction() -> Iterator[psycopg.Connection]:
    """One connection, one transaction: commits on success, rolls back on error."""
    with connect() as conn:
        with conn.transaction():
            yield conn


@contextmanager
def _use(conn: psycopg.Connection | None) -> Iterator[psycopg.Connection]:
    if conn is not None:
        yield conn
    else:
        with transaction() as own:
            yield own


def fetch_all(query: str, conn: psycopg.Connection | None = None, **params: Any) -> list[dict]:
    with _use(conn) as c:
        return c.execute(sql(query), params).fetchall()


def fetch_one(query: str, conn: psycopg.Connection | None = None, **params: Any) -> dict | None:
    with _use(conn) as c:
        return c.execute(sql(query), params).fetchone()


def execute(query: str, conn: psycopg.Connection | None = None, **params: Any) -> int:
    """Run a statement that returns no rows; returns the affected row count."""
    with _use(conn) as c:
        return c.execute(sql(query), params).rowcount
