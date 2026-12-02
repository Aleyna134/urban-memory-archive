"""The map: places confirmed or possibly active in a chosen year."""
from __future__ import annotations

from datetime import date

from flask import Blueprint, jsonify, render_template, request

from .. import db

bp = Blueprint("map", __name__)


def _places_in_year(year: int, place_type_id: int | None) -> list[dict]:
    rows = db.fetch_all("map/map_places", year=year, place_type_id=place_type_id)
    # Coordinates are numeric in the database; JSON and the page want plain numbers.
    return [{**row, "latitude": float(row["latitude"]), "longitude": float(row["longitude"])}
            for row in rows]


def _summary(places: list[dict]) -> dict:
    confirmed = sum(1 for place in places if place["certainty"] == "confirmed")
    return {"confirmed": confirmed, "possible": len(places) - confirmed}


@bp.get("/map")
def map_page():
    years = db.fetch_one("map/year_range")
    requested = request.args.get("year", type=int)
    if requested is None:
        requested = min(max(date.today().year, years["min_year"]), years["max_year"])
    type_id = request.args.get("type", type=int)
    places = _places_in_year(requested, type_id)
    return render_template(
        "map/map.html",
        years=years,
        year=requested,
        type_id=type_id,
        place_types=db.fetch_all("core/list_place_types", include_inactive=True),
        places=places,
        summary=_summary(places),
    )


@bp.get("/api/map")
def map_data():
    year = request.args.get("year", type=int)
    if year is None:
        return jsonify(error="year is required and must be a whole number"), 400
    raw_type = request.args.get("type", "")
    type_id = request.args.get("type", type=int)
    if raw_type != "" and type_id is None:
        return jsonify(error="type must be a whole number"), 400
    places = _places_in_year(year, type_id)
    return jsonify(year=year, places=places, **_summary(places))
