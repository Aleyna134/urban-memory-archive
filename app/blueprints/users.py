"""Registration, login and role management."""
from __future__ import annotations

from urllib.parse import urlsplit

import psycopg
from flask import Blueprint, flash, g, redirect, render_template, request, session, url_for
from werkzeug.security import check_password_hash, generate_password_hash

from .. import db
from ..auth import role_required
from ..errors import describe

bp = Blueprint("users", __name__)

ROLES = ("contributor", "curator", "admin")


def _safe_next(target: str | None) -> str:
    """Only follow a `next` address that stays on this site."""
    if (target and target.startswith("/") and not target.startswith("//")
            and "\\" not in target and not urlsplit(target).netloc):
        return target
    return url_for("home.index")


@bp.route("/register", methods=["GET", "POST"])
def register():
    if request.method == "POST":
        password = request.form.get("password", "")
        if len(password) < 8:
            flash("Choose a password of at least 8 characters.", "error")
        elif password != request.form.get("password_confirm", ""):
            flash("The two passwords do not match.", "error")
        else:
            try:
                user = db.fetch_one(
                    "users/create_user",
                    username=request.form.get("username", "").strip(),
                    email=request.form.get("email", "").strip(),
                    password_hash=generate_password_hash(password),
                )
            except psycopg.Error as error:
                flash(describe(error), "error")
            else:
                session.clear()
                session["user_id"] = user["user_id"]
                flash(f"Welcome, {user['username']}. Your account is a contributor account.", "success")
                return redirect(url_for("home.index"))
    return render_template("users/register.html", form=request.form)


@bp.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        user = db.fetch_one("users/get_user_by_login", login=request.form.get("login", "").strip())
        if user is None or not check_password_hash(user["password_hash"], request.form.get("password", "")):
            flash("Unknown user or wrong password.", "error")
        elif not user["is_active"]:
            flash("This account has been deactivated.", "error")
        else:
            session.clear()
            session["user_id"] = user["user_id"]
            flash(f"Logged in as {user['username']}.", "success")
            return redirect(_safe_next(request.form.get("next")))
    return render_template("users/login.html", form=request.form,
                           next=request.values.get("next", ""))


@bp.post("/logout")
def logout():
    session.clear()
    flash("Logged out.", "info")
    return redirect(url_for("home.index"))


@bp.get("/admin/users")
@role_required("admin")
def list_users():
    role = request.args.get("role") or None
    active = request.args.get("active") or None
    search = request.args.get("search", "").strip() or None
    users = db.fetch_all(
        "users/list_users",
        role=role,
        is_active=None if active is None else active == "yes",
        search=search,
    )
    return render_template("users/list.html", users=users, roles=ROLES,
                           filters={"role": role, "active": active, "search": search})


def _back_to_list():
    return redirect(url_for("users.list_users"))


@bp.post("/admin/users/<int:user_id>/role")
@role_required("admin")
def change_role(user_id: int):
    try:
        changed = db.fetch_one("users/change_role", user_id=user_id,
                               new_role=request.form.get("role", ""), actor_id=g.user["user_id"])
    except psycopg.Error as error:
        flash(describe(error), "error")
        return _back_to_list()
    if changed:
        flash(f"{changed['username']} is now {changed['new_role']} (was {changed['old_role']}).", "success")
    else:
        flash("Nothing was changed. The user already has that role, or is the last "
              "active admin and cannot be demoted.", "error")
    return _back_to_list()


@bp.post("/admin/users/<int:user_id>/active")
@role_required("admin")
def set_active(user_id: int):
    try:
        changed = db.fetch_one("users/set_active", user_id=user_id,
                               is_active=request.form.get("is_active") == "yes",
                               actor_id=g.user["user_id"])
    except psycopg.Error as error:
        flash(describe(error), "error")
        return _back_to_list()
    if changed:
        state = "activated" if changed["is_active"] else "deactivated"
        flash(f"{changed['username']} was {state}.", "success")
    else:
        flash("Nothing was changed. The last active admin cannot be deactivated.", "error")
    return _back_to_list()
