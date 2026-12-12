"""Registration, login and the admin user list, through the Flask routes."""
from __future__ import annotations

from urllib.parse import urlsplit

from werkzeug.security import generate_password_hash

from helpers import log_entries, make_user, unique


def set_password(conn, user_id: int, password: str) -> None:
    conn.execute("UPDATE app_user SET password_hash = %s WHERE user_id = %s",
                 (generate_password_hash(password), user_id))


def test_register_creates_a_contributor_and_sends_them_to_log_in(client, conn):
    name = unique("newcomer")
    response = client.post("/register", data={
        "username": name, "email": f"{name}@example.org",
        "password": "long-enough", "password_confirm": "long-enough",
    })
    assert response.status_code == 302
    location = urlsplit(response.headers["Location"])
    assert (location.path, location.query) == ("/login", "")
    row = conn.execute("SELECT role, password_hash FROM app_user WHERE username = %s", (name,)).fetchone()
    assert row["role"] == "contributor"
    assert row["password_hash"] != "long-enough"
    with client.session_transaction() as session:
        assert "user_id" not in session
    login_page = client.get(response.headers["Location"]).data
    assert b"Your account has been created. Please log in." in login_page
    assert b'name="login" value=""' in login_page
    assert b"Log out" not in login_page


def test_register_shows_the_database_message_for_a_taken_username(client, conn):
    make_user(conn, username="Taken_Name")
    response = client.post("/register", data={
        "username": "taken_name", "email": "other@example.org",
        "password": "long-enough", "password_confirm": "long-enough",
    })
    assert response.status_code == 200
    assert b"That username is already taken." in response.data


def test_login_and_logout(client, conn):
    user_id = make_user(conn, username=unique("reader"))
    set_password(conn, user_id, "correct horse")
    username = conn.execute("SELECT username FROM app_user WHERE user_id = %s", (user_id,)).fetchone()["username"]

    assert b"Unknown user or wrong password." in client.post(
        "/login", data={"login": username, "password": "wrong"}).data
    assert client.post("/login", data={"login": username.upper(), "password": "correct horse"}).status_code == 302
    assert b"Log out" in client.get("/").data
    client.post("/logout")
    assert b"Log out" not in client.get("/").data


def test_inactive_user_cannot_log_in(client, conn):
    user_id = make_user(conn, username=unique("gone"), is_active=False)
    set_password(conn, user_id, "correct horse")
    username = conn.execute("SELECT username FROM app_user WHERE user_id = %s", (user_id,)).fetchone()["username"]
    response = client.post("/login", data={"login": username, "password": "correct horse"})
    assert b"This account has been deactivated." in response.data
    assert b"Log out" not in client.get("/").data


def test_deactivated_user_loses_the_session(client, conn, login):
    user_id = make_user(conn)
    login(user_id)
    assert b"Log out" in client.get("/").data
    conn.execute("UPDATE app_user SET is_active = false WHERE user_id = %s", (user_id,))
    assert b"Log out" not in client.get("/").data


def test_user_list_is_for_admins_only(client, conn, login):
    assert client.get("/admin/users").status_code == 302
    login(make_user(conn, role="curator"))
    assert client.get("/admin/users").status_code == 403
    login(make_user(conn, role="admin"))
    assert client.get("/admin/users").status_code == 200


def test_admin_changes_a_role_and_it_is_logged(client, conn, login):
    admin = make_user(conn, role="admin")
    target = make_user(conn)
    login(admin)
    client.post(f"/admin/users/{target}/role", data={"role": "curator"})
    assert conn.execute("SELECT role FROM app_user WHERE user_id = %s", (target,)).fetchone()["role"] == "curator"
    assert len(log_entries(conn, "user", target, "role_changed")) == 1


def test_last_admin_cannot_be_demoted_through_the_page(client, conn, login):
    conn.execute("UPDATE app_user SET is_active = false WHERE role = 'admin'")
    admin = make_user(conn, role="admin")
    login(admin)
    response = client.post(f"/admin/users/{admin}/role", data={"role": "curator"}, follow_redirects=True)
    assert b"last" in response.data
    assert conn.execute("SELECT role FROM app_user WHERE user_id = %s", (admin,)).fetchone()["role"] == "admin"
