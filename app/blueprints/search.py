"""Searching places by name, type, neighbourhood and year."""
from __future__ import annotations

import psycopg
from flask import Blueprint, jsonify, render_template, request

from .. import db
from ..errors import describe

bp = Blueprint("search", __name__)

RESULT_LIMIT = 100
PICKER_LIMIT = 10


def _whole_number(form, key: str, label: str, errors: list[str]) -> int | None:
    """A filter value as an integer; None when the box is empty or not a number."""
    raw = (form.get(key) or "").strip()
    if not raw:
        return None
    try:
        return int(raw)
    except ValueError:
        errors.append(f"{label} must be a whole number.")
        return None


@bp.get("/search")
def search_page():
    args = request.args
    errors: list[str] = []
    name = (args.get("name") or "").strip() or None
    place_type_id = _whole_number(args, "type", "The type", errors)
    neighbourhood_id = _whole_number(args, "neighbourhood", "The neighbourhood", errors)
    year = _whole_number(args, "year", "The year", errors)

    results = None
    if not errors:
        try:
            results = db.fetch_all("search/search_places", name=name, place_type_id=place_type_id,
                                   neighbourhood_id=neighbourhood_id, year=year,
                                   limit=RESULT_LIMIT)
        except psycopg.Error as error:
            errors.append(describe(error))

    return render_template(
        "search/search.html",
        results=results, errors=errors, form=args, year=year, name=name,
        place_types=db.fetch_all("core/list_place_types", include_inactive=True),
        neighbourhoods=db.fetch_all("core/list_neighbourhoods"),
        limit=RESULT_LIMIT,
    )


@bp.get("/api/places/search")
def search_api():
    """Name search for the place picker of the submission form."""
    name = (request.args.get("name") or "").strip() or None
    if name is None:
        return jsonify([])
    rows = db.fetch_all("search/search_places", name=name, place_type_id=None,
                        neighbourhood_id=None, year=None, limit=PICKER_LIMIT)
    return jsonify([
        {"place_id": row["place_id"], "name": row["name"], "matched_name": row["matched_name"],
         "neighbourhood": row["neighbourhood"], "place_type": row["place_type"]}
        for row in rows
    ])
