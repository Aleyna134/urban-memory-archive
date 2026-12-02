"""Shared pytest fixtures.

Every test runs against the real PostgreSQL database named by DATABASE_URL,
inside one transaction that is rolled back afterwards, so tests leave nothing
behind and do not depend on the seed data.

    conn     a connection with an open transaction; pass it to app.db calls
             as conn=conn so the queries see the rows the test created
    client   a Flask test client whose requests run on that same connection
    login    logs a user into the client: login(user_id)
"""
from __future__ import annotations

from contextlib import contextmanager
from pathlib import Path

import pytest
from dotenv import load_dotenv

load_dotenv(Path(__file__).resolve().parent.parent / ".env")

from app import create_app, db  # noqa: E402


@pytest.fixture
def conn():
    connection = db.connect()
    try:
        # Open the transaction now. A `with connection.transaction()` block
        # entered later is then a savepoint inside it and cannot commit.
        connection.execute("SELECT 1")
        yield connection
    finally:
        connection.rollback()
        connection.close()


@pytest.fixture
def client(conn, monkeypatch):
    """Test client bound to the test's connection.

    The application normally opens a connection per transaction and commits.
    Here db.transaction() is replaced by a savepoint on the test connection:
    a failing request still rolls back only its own work, and everything
    disappears when the test ends.
    """

    @contextmanager
    def transaction_on_test_connection():
        with conn.transaction():
            yield conn

    monkeypatch.setattr(db, "transaction", transaction_on_test_connection)
    app = create_app()
    app.config.update(TESTING=True)
    return app.test_client()


@pytest.fixture
def login(client):
    def _login(user_id: int) -> None:
        with client.session_transaction() as session:
            session["user_id"] = user_id

    return _login
