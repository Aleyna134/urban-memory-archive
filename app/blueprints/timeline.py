"""The place page: header, timeline of names, addresses and types, details, memories."""
from __future__ import annotations

from datetime import date
from pathlib import Path
from typing import Any

from flask import Blueprint, abort, g, redirect, render_template, request

from .. import db
from ..display import address
from ..periods import describe_period
from .places import may_edit_place
from .submissions import IMAGE_EXTENSIONS, KINDS

bp = Blueprint("timeline", __name__)

# Each event has a tone (its CSS class and its place among events on the same
# date) and the word shown on its badge.
BADGES = {
    "opened": "Opened",
    "named": "Named",
    "renamed": "Renamed",
    "alias": "Alias",
    "located": "Located",
    "moved": "Moved",
    "type": "Type",
    "type-changed": "Type changed",
    "ended": "Ended",
    "closed": "Closed",
    "open": "Still open",
}
TONE_ORDER = {tone: position for position, tone in enumerate(BADGES)}
FIRST_TONE = {"name": "named", "address": "located", "type": "type"}
CHANGE_TONE = {"name": "renamed", "address": "moved", "type": "type-changed"}
DETAIL_LABEL = {"name": "Name", "address": "Address", "type": "Type"}
ENDED_TEXT = {
    "name": "Name {} no longer used",
    "address": "Left {}",
    "type": "No longer {}",
}

Bound = tuple[date | None, date | None]


def _bound(row: dict, side: str) -> Bound | None:
    """When a period starts or ends, as (earliest, latest); None when unknown or still open.

    An exact day is (day, day). The end of an exact period is its exclusive
    upper bound, the first day it no longer held, so a name that ends on the
    day the next one begins shares that date with it.
    """
    period = row["valid_period"]
    if period is not None:
        day = period.lower if side == "start" else period.upper
        return (day, day) if day is not None else None
    if side == "start":
        bound = (row["start_earliest"], row["start_latest"])
    elif row["is_ongoing"]:
        return None
    else:
        bound = (row["end_earliest"], row["end_latest"])
    return bound if any(bound) else None


def _is_open(row: dict) -> bool:
    period = row["valid_period"]
    return period.upper is None if period is not None else bool(row["is_ongoing"])


def _event(tone: str, text: str = "", previous: str | None = None, note: str | None = None,
           first_of: str | None = None) -> dict[str, Any]:
    return {"tone": tone, "badge": BADGES[tone], "text": text, "previous": previous,
            "note": note, "first_of": first_of, "details": []}


def _whole_years(earliest: date, latest: date) -> bool:
    return (earliest.month, earliest.day, latest.month, latest.day) == (1, 1, 12, 31)


def _describe_bound(bound: Bound) -> tuple[str, str, bool]:
    """The year shown large, the date line under it, and whether the date is exact."""
    earliest, latest = bound
    if earliest is not None and earliest == latest:
        return str(earliest.year), earliest.isoformat(), True
    if earliest is not None and latest is not None:
        year = str(earliest.year) if earliest.year == latest.year else f"{earliest.year}–{latest.year}"
        if _whole_years(earliest, latest):
            when = (f"sometime in {earliest.year}" if earliest.year == latest.year
                    else f"sometime between {earliest.year} and {latest.year}")
        else:
            when = f"sometime between {earliest} and {latest}"
        return year, when, False
    if earliest is not None:
        return f"{earliest.year} or later", f"on or after {earliest}", False
    return f"By {latest.year}", f"by {latest}", False


def _sort_key(bound: Bound) -> tuple[date, date]:
    earliest, latest = bound
    return (earliest or latest, latest or earliest)


def build_timeline(rows: list[dict]) -> dict:
    """The rows of place_timeline as dated points of one vertical timeline.

    The lifetime gives the opening and the closing, or a final "still open"
    point. Names, addresses and types each form a chain in the order the
    query returns them: the first of a chain is what the place was called,
    where it stood and what it was, and every later one is a change from the
    one before (renamed, moved, type changed). Aliases are names held beside
    the main one. Events whose dates are the same, exact day or uncertain
    window alike, become one point. A row whose start is not known at all is
    listed apart, with its period in words, so nothing in it is lost.
    """
    rows = [{**row, "label": address(row["label"])} if row["kind"] == "address" else row
            for row in rows]
    points: dict[Bound, list[dict]] = {}
    undated: list[dict] = []

    def add(bound: Bound, event: dict) -> None:
        points.setdefault(bound, []).append(event)

    lifetime = next((row for row in rows if row["kind"] == "lifetime"), None)
    still_open = lifetime is not None and _is_open(lifetime)
    life_end = _bound(lifetime, "end") if lifetime else None
    closed_on_unknown_date = lifetime is not None and life_end is None and not still_open
    if lifetime is not None:
        opened = _bound(lifetime, "start")
        if opened is not None:
            add(opened, _event("opened"))
            if closed_on_unknown_date:
                undated.append(_event("closed", note="date unknown"))
        else:
            undated.append(_event("opened", note=describe_period(lifetime)))
        if life_end is not None:
            add(life_end, _event("closed"))

    for kind in ("name", "address", "type"):
        chain = []
        for row in rows:
            if row["kind"] != kind:
                continue
            is_alias = row["detail"] == "alias"
            start = _bound(row, "start")
            if start is None:
                undated.append(_event("alias" if is_alias else FIRST_TONE[kind], row["label"],
                                      note=describe_period(row)))
            elif is_alias:
                add(start, _event("alias", f"Also known as {row['label']}"))
                end = _bound(row, "end")
                if end is not None and end != life_end:
                    add(end, _event("ended", f"Alias {row['label']} no longer used"))
            else:
                chain.append(row)

        for index, row in enumerate(chain):
            previous = chain[index - 1] if index else None
            following = chain[index + 1] if index + 1 < len(chain) else None
            if previous is None:
                add(_bound(row, "start"), _event(FIRST_TONE[kind], row["label"], first_of=kind))
            else:
                add(_bound(row, "start"), _event(CHANGE_TONE[kind], row["label"], previous=previous["label"]))
            end = _bound(row, "end")
            if end is not None:
                if end != life_end and (following is None or _bound(following, "start") != end):
                    add(end, _event("ended", ENDED_TEXT[kind].format(row["label"])))
            elif following is None and not _is_open(row) and not closed_on_unknown_date:
                undated.append(_event("ended", ENDED_TEXT[kind].format(row["label"]),
                                      note="end date unknown"))

    timeline = []
    for bound in sorted(points, key=_sort_key):
        events = sorted(points[bound], key=lambda event: TONE_ORDER[event["tone"]])
        opening = next((event for event in events if event["tone"] == "opened"), None)
        if opening is not None:
            # What the place was called, where it stood and what it was when it
            # opened are told with the opening rather than as events of their own.
            firsts = [event for event in events if event["first_of"]]
            opening["details"] = [{"label": DETAIL_LABEL[event["first_of"]], "value": event["text"]}
                                  for event in firsts]
            events = [event for event in events if not event["first_of"]]
        year, when, exact = _describe_bound(bound)
        timeline.append({"year": year, "when": when, "marker": "exact" if exact else "uncertain",
                         "events": events})
    if still_open:
        timeline.append({"year": "Today", "when": None, "marker": "open",
                         "events": [_event("open")]})
    return {"points": timeline, "undated": undated}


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
             "label": address(row["label"]), "period": describe_period(row)}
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
    user = g.user
    return render_template(
        "timeline/place.html",
        place=place,
        timeline=build_timeline(rows),
        markers=_map_markers(rows),
        detail_groups=_detail_groups(place_id),
        memories=_memories(place_id),
        merged_sources=merged_sources,
        arrived_from=arrived_from,
        may_edit=user is not None and may_edit_place(user, place["created_by"], place["review_status"]),
    )
