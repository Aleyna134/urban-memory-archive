"""The place page: header, timeline of names, addresses and types, details, memories."""
from __future__ import annotations

import math
from datetime import date
from pathlib import Path

from flask import Blueprint, abort, g, redirect, render_template, request

from .. import db
from ..periods import describe_period
from .places import may_edit_place
from .submissions import IMAGE_EXTENSIONS, KINDS

bp = Blueprint("timeline", __name__)

TICK_STEPS = (1, 2, 5, 10, 20, 25, 50, 100, 200, 500)
MAX_TICKS = 8
MIN_BAR_WIDTH = 0.8  # percent of the chart, so a one-day period stays visible


def _year_fraction(day: date) -> float:
    return day.year + (day.timetuple().tm_yday - 1) / 365


def build_chart(rows: list[dict]) -> dict | None:
    """Positions for the bar chart of the timeline rows, or None when no row has a known bound.

    Only presentation is computed here: the rows arrive ordered and with their
    period bounds from the query. A bar from an unknown start begins at the
    left edge and one with an open end runs to the right edge; both are drawn
    faded. A row with neither bound known has no bar.
    """
    bounds = [_year_fraction(day) for row in rows
              for day in (row["period_start"], row["period_end"]) if day is not None]
    if not bounds:
        return None
    low = math.floor(min(bounds))
    high = math.ceil(max(bounds))
    if high <= low:
        high = low + 1
    span = high - low
    step = next((s for s in TICK_STEPS if span / s <= MAX_TICKS), TICK_STEPS[-1])
    first_tick = math.ceil(low / step) * step
    ticks = [{"year": year, "left": (year - low) / span * 100}
             for year in range(first_tick, high + 1, step)]
    bars = []
    for row in rows:
        start, end = row["period_start"], row["period_end"]
        if start is None and end is None:
            bars.append(None)
            continue
        left = (_year_fraction(start) - low) / span * 100 if start else 0.0
        right = (_year_fraction(end) - low) / span * 100 if end else 100.0
        bars.append({
            "left": left,
            "width": max(right - left, MIN_BAR_WIDTH),
            "open_start": start is None,
            "open_end": end is None,
        })
    return {"ticks": ticks, "bars": bars}


def _viewer_may_see(place: dict) -> bool:
    """An approved place is public; any other is shown to its creator, curators and admins."""
    if place["review_status"] == "approved":
        return True
    user = g.user
    if user is None:
        return False
    return user["user_id"] == place["created_by"] or user["role"] in ("curator", "admin")


def _detail_groups(place_id: int) -> list[dict]:
    """For each type the place has held, its detail fields that have a value."""
    groups = []
    for held in db.fetch_all("timeline/list_place_types_held", place_id=place_id):
        fields = db.fetch_all("place_types/get_place_details", place_id=place_id,
                              place_type_id=held["place_type_id"])
        filled = [field for field in fields if field["value"] is not None]
        if filled:
            groups.append({"type": held, "fields": filled})
    return groups


def _memories(place_id: int) -> list[dict]:
    rows = db.fetch_all("submissions/list_for_place", place_id=place_id)
    return [{**row, "kind_label": KINDS[row["kind"]],
             "is_image": Path(row["file_path"] or "").suffix.lower() in IMAGE_EXTENSIONS}
            for row in rows]


def _map_markers(rows: list[dict]) -> list[dict]:
    return [{"lat": row["latitude"], "lng": row["longitude"],
             "label": row["label"], "period": describe_period(row)}
            for row in rows
            if row["kind"] == "address" and row["latitude"] is not None
            and row["longitude"] is not None]


@bp.get("/places/<int:place_id>")
def show_place(place_id: int):
    resolved = db.fetch_one("timeline/resolve_place", place_id=place_id)
    if resolved is None:
        abort(404)
    if resolved["was_merged"]:
        return redirect(f"/places/{resolved['resolved_place_id']}?from={place_id}")

    place = db.fetch_one("timeline/get_place_header", place_id=place_id)
    if place is None or not _viewer_may_see(place):
        abort(404)

    merged_sources = db.fetch_all("timeline/list_merged_sources", place_id=place_id)
    arrived_from = request.args.get("from", type=int)
    if arrived_from not in {source["source_place_id"] for source in merged_sources}:
        arrived_from = None

    rows = db.fetch_all("timeline/place_timeline", place_id=place_id)
    chart = build_chart(rows)
    events = [{**row, "bar": chart["bars"][index] if chart else None}
              for index, row in enumerate(rows)]
    user = g.user
    return render_template(
        "timeline/place.html",
        place=place,
        events=events,
        chart=chart,
        markers=_map_markers(rows),
        detail_groups=_detail_groups(place_id),
        memories=_memories(place_id),
        merged_sources=merged_sources,
        arrived_from=arrived_from,
        may_edit=user is not None and may_edit_place(user, place["created_by"], place["review_status"]),
    )
