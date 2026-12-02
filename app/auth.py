"""Session handling and the role decorators shared by every blueprint.

The session stores only the user id. The user row is read again on each
request, so a deactivated account or a changed role takes effect immediately.
Routes use these decorators for navigation; the database functions and
triggers check the acting user's role again where they exist.
"""
from __future__ import annotations

from functools import wraps

from flask import Flask, abort, flash, g, redirect, request, session, url_for

from . import db


def init_app(app: Flask) -> None:
    @app.before_request
    def load_current_user() -> None:
        g.user = None
        user_id = session.get("user_id")
        if user_id is None:
            return
        user = db.fetch_one("users/get_user_by_id", user_id=user_id)
        if user is None or not user["is_active"]:
            session.clear()
            return
        g.user = user

    @app.context_processor
    def inject_current_user() -> dict:
        return {"current_user": g.get("user")}


def login_required(view):
    @wraps(view)
    def wrapped(*args, **kwargs):
        if g.user is None:
            flash("Please log in to continue.", "info")
            return redirect(url_for("users.login", next=request.full_path.rstrip("?")))
        return view(*args, **kwargs)

    return wrapped


def role_required(*roles: str):
    """Allow only logged-in users holding one of `roles`."""

    def decorator(view):
        @wraps(view)
        @login_required
        def wrapped(*args, **kwargs):
            if g.user["role"] not in roles:
                abort(403)
            return view(*args, **kwargs)

        return wrapped

    return decorator
