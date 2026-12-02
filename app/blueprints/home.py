"""Landing page."""
from __future__ import annotations

from flask import Blueprint, render_template

from .. import db

bp = Blueprint("home", __name__)


@bp.get("/")
def index():
    return render_template("home.html", totals=db.fetch_one("core/archive_totals"))
