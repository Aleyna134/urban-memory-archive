"""Reading a period from the shared form partial and showing one on a page.

The period form (templates/_period_form.html) offers three choices that map
one-to-one to the six temporal columns every history table carries:

    exact      start, end or "still open"        -> valid_period
    uncertain  earliest/latest start and end,    -> start_earliest .. end_latest,
               or "still open"                      is_ongoing
    unknown    nothing                            -> all NULL

read_period() only moves the submitted values into query parameters. Whether
they form a valid period is decided by the database (the CHECK constraint on
each table); nothing is validated or filled in here.
"""
from __future__ import annotations

from typing import Any, Mapping

from flask import Flask

PERIOD_PARAMS = (
    "is_exact", "valid_start", "valid_end",
    "start_earliest", "start_latest", "end_earliest", "end_latest", "is_ongoing",
)


def read_period(form: Mapping[str, str], prefix: str = "") -> dict[str, Any]:
    """Query parameters for the period fields named `<prefix>mode`, `<prefix>start`, ..."""

    def value(field: str) -> str | None:
        return (form.get(prefix + field) or "").strip() or None

    mode = value("mode") or "unknown"
    params: dict[str, Any] = dict.fromkeys(PERIOD_PARAMS)
    params["is_exact"] = mode == "exact"
    params["is_ongoing"] = False
    if mode == "exact":
        params["is_ongoing"] = value("exact_ongoing") is not None
        params["valid_start"] = value("start")
        params["valid_end"] = None if params["is_ongoing"] else value("end")
    elif mode == "uncertain":
        params["is_ongoing"] = value("uncertain_ongoing") is not None
        params["start_earliest"] = value("start_earliest")
        params["start_latest"] = value("start_latest")
        if not params["is_ongoing"]:
            params["end_earliest"] = value("end_earliest")
            params["end_latest"] = value("end_latest")
    return params


def form_values(row: Mapping[str, Any] | None) -> dict[str, Any]:
    """Values for pre-filling the period form from a stored row."""
    if row is None:
        return {"mode": "exact"}
    period = row.get("valid_period")
    if period is not None:
        return {
            "mode": "exact",
            "start": period.lower,
            "end": period.upper,
            "exact_ongoing": period.upper is None,
        }
    bounds = {k: row.get(k) for k in ("start_earliest", "start_latest", "end_earliest", "end_latest")}
    if row.get("is_ongoing") or any(v is not None for v in bounds.values()):
        return {"mode": "uncertain", "uncertain_ongoing": bool(row.get("is_ongoing")), **bounds}
    return {"mode": "unknown"}


def posted_values(form: Mapping[str, str], prefix: str = "") -> dict[str, Any]:
    """Values for showing the period form again with what the user typed."""
    fields = ("mode", "start", "end", "exact_ongoing", "uncertain_ongoing",
              "start_earliest", "start_latest", "end_earliest", "end_latest")
    return {f: form.get(prefix + f) for f in fields if form.get(prefix + f)}


def _window(earliest, latest, verb: str) -> str:
    if earliest and latest:
        return f"{verb} between {earliest} and {latest}"
    if earliest:
        return f"{verb} on or after {earliest}"
    if latest:
        return f"{verb} by {latest}"
    return f"{verb} date unknown"


def describe_period(row: Mapping[str, Any]) -> str:
    """One readable line for a row carrying the six temporal columns."""
    period = row.get("valid_period")
    if period is not None:
        if period.upper is None:
            return f"{period.lower} – still open"
        return f"{period.lower} – {period.upper}"
    start = (row.get("start_earliest"), row.get("start_latest"))
    end = (row.get("end_earliest"), row.get("end_latest"))
    if not any(start) and not any(end) and not row.get("is_ongoing"):
        return "period unknown"
    ending = "still open" if row.get("is_ongoing") else _window(*end, "ended")
    return f"{_window(*start, 'started')}; {ending}"


def init_app(app: Flask) -> None:
    app.add_template_filter(describe_period, "period")
    app.add_template_global(form_values, "period_form_values")
