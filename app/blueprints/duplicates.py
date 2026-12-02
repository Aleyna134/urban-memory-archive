"""Duplicate candidates: places with similar names that lie close together."""
from __future__ import annotations

from decimal import Decimal

import psycopg
from flask import Blueprint, abort, flash, g, redirect, render_template, request

from .. import db
from ..auth import role_required
from ..errors import describe

bp = Blueprint("duplicates", __name__, url_prefix="/duplicates")

DEFAULT_MIN_SIMILARITY = 0.5
DEFAULT_MAX_KM = 0.5
LOWEST_SIMILARITY = 0.3
LARGEST_DISTANCE_KM = 50


@bp.app_template_filter("distance")
def format_distance(km: Decimal | None) -> str:
    """Kilometres, or whole metres when under one kilometre."""
    if km is None:
        return "unknown"
    if km < 1:
        return f"{round(km * 1000)} m"
    return f"{km:.2f} km"


def _number(name: str, default: float, valid, rule: str, problems: list[str]) -> float:
    """A float from the query string; falls back to the default with a message."""
    raw = request.args.get(name)
    if raw is None or raw.strip() == "":
        return default
    try:
        value = float(raw)
    except ValueError:
        value = None
    if value is None or not valid(value):
        problems.append(rule)
        return default
    return value


@bp.get("")
@role_required("curator", "admin")
def candidates():
    problems: list[str] = []
    min_similarity = _number(
        "min_similarity", DEFAULT_MIN_SIMILARITY,
        lambda v: LOWEST_SIMILARITY <= v <= 1,
        f"Minimum similarity must be a number from {LOWEST_SIMILARITY} to 1; "
        f"{DEFAULT_MIN_SIMILARITY} is used.", problems)
    max_km = _number(
        "max_km", DEFAULT_MAX_KM,
        lambda v: 0 < v <= LARGEST_DISTANCE_KM,
        f"Maximum distance must be a number above 0 and at most {LARGEST_DISTANCE_KM} km; "
        f"{DEFAULT_MAX_KM} km is used.", problems)
    rows = db.fetch_all("duplicates/list_candidates", min_similarity=min_similarity, max_km=max_km)
    return render_template("duplicates/list.html", rows=rows, problems=problems,
                           min_similarity=min_similarity, max_km=max_km,
                           lowest_similarity=LOWEST_SIMILARITY, largest_distance=LARGEST_DISTANCE_KM)


@bp.get("/<int:a>/<int:b>")
@role_required("curator", "admin")
def compare(a: int, b: int):
    sides = db.fetch_all("duplicates/get_pair", place_a_id=a, place_b_id=b)
    if len(sides) < 2:
        abort(404)
    histories = {
        side["place_id"]: {
            "names": db.fetch_all("places/list_names", place_id=side["place_id"]),
            "addresses": db.fetch_all("places/list_addresses", place_id=side["place_id"]),
            "types": db.fetch_all("places/list_types", place_id=side["place_id"]),
        }
        for side in sides
    }
    can_merge = all(side["status"] != "merged" for side in sides)
    return render_template("duplicates/compare.html", sides=sides, histories=histories,
                           pair=sides[0], can_merge=can_merge)


@bp.post("/<int:a>/<int:b>/dismiss")
@role_required("curator", "admin")
def dismiss(a: int, b: int):
    try:
        row = db.fetch_one("duplicates/dismiss_pair", place_a_id=a, place_b_id=b,
                           actor_id=g.user["user_id"])
    except psycopg.Error as error:
        flash(describe(error), "error")
    else:
        if row is None:
            flash("Nothing was changed.", "warning")
        else:
            flash("The pair is marked as not duplicates and will no longer be suggested.", "success")
    return redirect("/duplicates")
