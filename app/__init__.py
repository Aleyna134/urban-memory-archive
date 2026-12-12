"""Urban Memory Archive — Flask application package."""
from __future__ import annotations

import os
import secrets
from pathlib import Path

from dotenv import load_dotenv
from flask import Flask, render_template

from . import auth, display, periods


def create_app() -> Flask:
    load_dotenv(Path(__file__).resolve().parent.parent / ".env")

    # Sessions are signed with this key, so a publicly known value would let
    # anyone forge a login. Without a key of its own the application makes one
    # up for this run; logins then last until the server restarts.
    secret_key = os.environ.get("FLASK_SECRET_KEY", "")
    if secret_key in ("", "change-me"):
        secret_key = secrets.token_hex(32)

    app = Flask(__name__, instance_relative_config=True)
    app.config.update(
        SECRET_KEY=secret_key,
        SESSION_COOKIE_SAMESITE="Lax",
        UPLOAD_FOLDER=str(Path(app.instance_path) / "uploads"),
        MAX_CONTENT_LENGTH=16 * 1024 * 1024,
    )
    Path(app.config["UPLOAD_FOLDER"]).mkdir(parents=True, exist_ok=True)

    auth.init_app(app)
    display.init_app(app)
    periods.init_app(app)

    from .blueprints import (admin, collections, duplicates, home, map_view, merges, moderation, place_types,
                             places, reports, search, submissions, timeline, users)

    app.register_blueprint(home.bp)
    app.register_blueprint(search.bp)
    app.register_blueprint(submissions.bp)
    app.register_blueprint(users.bp)
    app.register_blueprint(place_types.bp)
    app.register_blueprint(places.bp)
    app.register_blueprint(moderation.bp)
    app.register_blueprint(reports.bp)
    app.register_blueprint(collections.bp)
    app.register_blueprint(map_view.bp)
    app.register_blueprint(timeline.bp)
    app.register_blueprint(admin.bp)
    app.register_blueprint(duplicates.bp)
    app.register_blueprint(merges.bp)

    @app.errorhandler(403)
    def forbidden(error):
        return render_template("errors/403.html"), 403

    @app.errorhandler(404)
    def not_found(error):
        return render_template("errors/404.html"), 404

    @app.errorhandler(413)
    def too_large(error):
        return render_template("errors/413.html"), 413

    return app
