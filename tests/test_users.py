"""Query tests for registration, login lookup and role management (app/sql/users/).

Every test builds its own users. The last-admin rule counts all active admins
in the table, so tests about it first deactivate any admin already present;
the test transaction is rolled back, so this never outlives the test.
"""
from __future__ import annotations

import psycopg.errors as pg

from app import db
from tests.helpers import log_entries, make_user, rejected, unique

USER_COLUMNS = ["user_id", "username", "email", "role", "is_active", "created_at"]


def deactivate_existing_admins(conn) -> None:
    conn.execute("UPDATE app_user SET is_active = false WHERE role = 'admin' AND is_active")


def role_of(conn, user_id) -> str:
    return db.fetch_one("users/get_user_by_id", conn=conn, user_id=user_id)["role"]


def is_active(conn, user_id) -> bool:
    return db.fetch_one("users/get_user_by_id", conn=conn, user_id=user_id)["is_active"]


def change_role(conn, user_id, new_role, actor_id):
    return db.fetch_one("users/change_role", conn=conn,
                        user_id=user_id, new_role=new_role, actor_id=actor_id)


def set_active(conn, user_id, active, actor_id):
    return db.fetch_one("users/set_active", conn=conn,
                        user_id=user_id, is_active=active, actor_id=actor_id)


# --- registration --------------------------------------------------------------

def test_create_user_makes_an_active_contributor(conn):
    username = unique("Newcomer")
    row = db.fetch_one("users/create_user", conn=conn, username=username,
                       email=f"{username}@example.org", password_hash="hash")

    assert list(row) == ["user_id", "username", "role"]
    assert row["username"] == username
    assert row["role"] == "contributor"
    assert is_active(conn, row["user_id"]) is True


def test_username_differing_only_in_case_is_refused(conn):
    username = unique("Ayten")
    db.fetch_one("users/create_user", conn=conn, username=username,
                 email=f"first_{username}@example.org", password_hash="hash")

    with rejected(conn, pg.UniqueViolation):
        db.fetch_one("users/create_user", conn=conn, username=username.upper(),
                     email=f"second_{username}@example.org", password_hash="hash")


def test_email_differing_only_in_case_is_refused(conn):
    email = f"{unique('mail')}@example.org"
    db.fetch_one("users/create_user", conn=conn, username=unique("first"),
                 email=email, password_hash="hash")

    with rejected(conn, pg.UniqueViolation):
        db.fetch_one("users/create_user", conn=conn, username=unique("second"),
                     email=email.upper(), password_hash="hash")


def test_email_without_at_sign_is_refused(conn):
    with rejected(conn, pg.CheckViolation):
        db.fetch_one("users/create_user", conn=conn, username=unique("noemail"),
                     email="not-an-email", password_hash="hash")


# --- lookups -------------------------------------------------------------------

def test_get_user_by_id_has_no_password_hash(conn):
    user_id = make_user(conn, role="curator")

    row = db.fetch_one("users/get_user_by_id", conn=conn, user_id=user_id)

    assert list(row) == USER_COLUMNS
    assert row["user_id"] == user_id
    assert row["role"] == "curator"


def test_get_user_by_id_unknown_id_returns_nothing(conn):
    assert db.fetch_one("users/get_user_by_id", conn=conn, user_id=-1) is None


def test_get_user_by_login_matches_username_or_email_ignoring_case(conn):
    username = unique("Leyla")
    user_id = make_user(conn, username=username)

    by_name = db.fetch_one("users/get_user_by_login", conn=conn, login=username.upper())
    by_email = db.fetch_one("users/get_user_by_login", conn=conn,
                            login=f"{username}@EXAMPLE.ORG")

    assert list(by_name) == USER_COLUMNS + ["password_hash"]
    assert by_name["user_id"] == by_email["user_id"] == user_id
    assert by_name["password_hash"] == "not-a-real-hash"


def test_get_user_by_login_returns_inactive_user_flagged_inactive(conn):
    username = unique("former")
    user_id = make_user(conn, username=username, is_active=False)

    row = db.fetch_one("users/get_user_by_login", conn=conn, login=username)

    assert row["user_id"] == user_id
    assert row["is_active"] is False


def test_get_user_by_login_unknown_login_returns_nothing(conn):
    assert db.fetch_one("users/get_user_by_login", conn=conn, login=unique("nobody")) is None


def test_get_user_by_login_prefers_the_username_match(conn):
    # One user's username is spelled like another user's email address.
    email = f"{unique('shared')}@example.org"
    by_email_user = db.fetch_one("users/create_user", conn=conn, username=unique("owner"),
                                 email=email, password_hash="hash")["user_id"]
    by_name_user = db.fetch_one("users/create_user", conn=conn, username=email,
                                email=f"other_{email}", password_hash="hash")["user_id"]

    row = db.fetch_one("users/get_user_by_login", conn=conn, login=email)

    assert row["user_id"] == by_name_user != by_email_user


# --- admin list ----------------------------------------------------------------

def test_list_users_filters_and_orders_by_username(conn):
    tag = unique("listtag")
    bea = make_user(conn, role="curator", username=f"Bea_{tag}")
    ali = make_user(conn, role="contributor", username=f"ali_{tag}")
    can = make_user(conn, role="curator", username=f"Can_{tag}", is_active=False)

    def ids(**filters):
        params = {"role": None, "is_active": None, "search": None} | filters
        return [r["user_id"] for r in db.fetch_all("users/list_users", conn=conn, **params)]

    assert ids(search=tag) == [ali, bea, can]
    assert ids(search=tag.upper(), role="curator") == [bea, can]
    assert ids(search=tag, is_active=True) == [ali, bea]
    assert ids(search=tag, role="curator", is_active=False) == [can]
    assert ids(search=f"bea_{tag}@EXAMPLE") == [bea]

    row = db.fetch_all("users/list_users", conn=conn, role=None, is_active=None, search=tag)[0]
    assert list(row) == USER_COLUMNS


def test_list_users_search_treats_wildcards_literally(conn):
    tag = unique("wild")
    make_user(conn, username=f"{tag}_plain")

    rows = db.fetch_all("users/list_users", conn=conn, role=None, is_active=None,
                        search=f"{tag}%")

    assert rows == []


# --- change role ---------------------------------------------------------------

def test_change_role_updates_and_writes_one_log_row(conn):
    admin = make_user(conn, role="admin")
    user = make_user(conn)

    row = change_role(conn, user, "curator", admin)

    assert row == {"user_id": user, "username": row["username"],
                   "old_role": "contributor", "new_role": "curator"}
    assert role_of(conn, user) == "curator"
    entries = log_entries(conn, "user", user)
    assert len(entries) == 1
    assert entries[0]["action"] == "role_changed"
    assert entries[0]["actor_id"] == admin
    assert entries[0]["note"] == "contributor -> curator"


def test_change_role_to_the_same_role_changes_nothing(conn):
    admin = make_user(conn, role="admin")
    user = make_user(conn, role="curator")

    assert change_role(conn, user, "curator", admin) is None
    assert log_entries(conn, "user", user) == []


def test_change_role_unknown_user_returns_nothing(conn):
    admin = make_user(conn, role="admin")

    assert change_role(conn, -1, "curator", admin) is None


def test_change_role_by_non_admin_changes_nothing(conn):
    curator = make_user(conn, role="curator")
    user = make_user(conn)

    assert change_role(conn, user, "curator", curator) is None
    assert role_of(conn, user) == "contributor"
    assert log_entries(conn, "user", user) == []


def test_change_role_by_inactive_admin_changes_nothing(conn):
    former_admin = make_user(conn, role="admin", is_active=False)
    user = make_user(conn)

    assert change_role(conn, user, "admin", former_admin) is None
    assert role_of(conn, user) == "contributor"


def test_change_role_to_invalid_role_is_rejected(conn):
    admin = make_user(conn, role="admin")
    user = make_user(conn)

    with rejected(conn, pg.CheckViolation):
        change_role(conn, user, "superuser", admin)
    assert log_entries(conn, "user", user) == []


def test_last_active_admin_cannot_be_demoted(conn):
    deactivate_existing_admins(conn)
    admin = make_user(conn, role="admin")
    make_user(conn, role="admin", is_active=False)

    assert change_role(conn, admin, "curator", admin) is None
    assert role_of(conn, admin) == "admin"
    assert log_entries(conn, "user", admin) == []
    assert db.fetch_one("users/count_active_admins", conn=conn) == {"active_admins": 1}


def test_admin_can_be_demoted_while_another_active_admin_remains(conn):
    deactivate_existing_admins(conn)
    first = make_user(conn, role="admin")
    second = make_user(conn, role="admin")

    assert change_role(conn, second, "contributor", first)["old_role"] == "admin"
    assert role_of(conn, second) == "contributor"
    # Now first is the only active admin and may not demote themselves.
    assert change_role(conn, first, "curator", first) is None


def test_inactive_admin_can_be_demoted_by_the_last_active_admin(conn):
    deactivate_existing_admins(conn)
    admin = make_user(conn, role="admin")
    dormant = make_user(conn, role="admin", is_active=False)

    assert change_role(conn, dormant, "contributor", admin) is not None
    assert role_of(conn, dormant) == "contributor"


# --- activate / deactivate -----------------------------------------------------

def test_set_active_deactivates_and_reactivates_without_logging(conn):
    admin = make_user(conn, role="admin")
    user = make_user(conn)

    row = set_active(conn, user, False, admin)
    assert row == {"user_id": user, "username": row["username"], "is_active": False}
    assert is_active(conn, user) is False

    assert set_active(conn, user, True, admin)["is_active"] is True
    assert log_entries(conn, "user", user) == []


def test_set_active_to_the_current_value_changes_nothing(conn):
    admin = make_user(conn, role="admin")
    user = make_user(conn)

    assert set_active(conn, user, True, admin) is None


def test_set_active_by_non_admin_changes_nothing(conn):
    curator = make_user(conn, role="curator")
    user = make_user(conn)

    assert set_active(conn, user, False, curator) is None
    assert is_active(conn, user) is True


def test_last_active_admin_cannot_be_deactivated(conn):
    deactivate_existing_admins(conn)
    admin = make_user(conn, role="admin")

    assert set_active(conn, admin, False, admin) is None
    assert is_active(conn, admin) is True


def test_admin_can_be_deactivated_while_another_active_admin_remains(conn):
    deactivate_existing_admins(conn)
    first = make_user(conn, role="admin")
    second = make_user(conn, role="admin")

    assert set_active(conn, second, False, first) is not None
    assert is_active(conn, second) is False
    # first is now the last active admin.
    assert set_active(conn, first, False, first) is None
    assert db.fetch_one("users/count_active_admins", conn=conn) == {"active_admins": 1}
