"""Reports: place-type trend per neighbourhood, most remembered places, places without a verified source."""
from __future__ import annotations

from itertools import groupby
from math import ceil

from flask import Blueprint, render_template, request

from .. import db

bp = Blueprint("reports", __name__)

MOST_REMEMBERED_LIMIT = 20

CHART_WIDTH = 760
CHART_HEIGHT = 340
CHART_MARGIN = {"left": 44, "right": 16, "top": 14, "bottom": 34}
MAX_Y_TICKS = 6
SERIES_COLOURS = ["#1d5fa8", "#b45309", "#1d6b3a", "#9b1c1c", "#6d28d9", "#0f766e", "#be185d", "#4b5563"]


def _chosen_neighbourhood(neighbourhoods: list[dict]) -> dict | None:
    """The listed neighbourhood named by ?neighbourhood_id=, or None for a missing or unknown value."""
    raw = (request.args.get("neighbourhood_id") or "").strip()
    try:
        wanted = int(raw)
    except ValueError:
        return None
    return next((n for n in neighbourhoods if n["neighbourhood_id"] == wanted), None)


def _type_series(rows: list[dict]) -> list[dict]:
    """Group the trend rows (ordered by type, then year) into one entry per type."""
    series = []
    for _, group in groupby(rows, key=lambda row: row["place_type_id"]):
        years = list(group)
        series.append({
            "place_type": years[0]["place_type"],
            "first_year_total": years[0]["first_year_total"],
            "last_year_total": years[0]["last_year_total"],
            "change": years[0]["change"],
            "trend": years[0]["trend"],
            "years": years,
        })
    return series


def _line_chart(series: list[dict]) -> dict:
    """Pixel geometry for the SVG chart: axis ticks and, per type, a confirmed and a total polyline."""
    margin = CHART_MARGIN
    plot_width = CHART_WIDTH - margin["left"] - margin["right"]
    plot_height = CHART_HEIGHT - margin["top"] - margin["bottom"]
    years = [row["year"] for row in series[0]["years"]]
    highest = max(row["confirmed_count"] + row["possible_count"] for item in series for row in item["years"])
    step = max(1, ceil(highest / (MAX_Y_TICKS - 1)))
    top = max(step, ceil(highest / step) * step)

    def x_at(index: int) -> float:
        return margin["left"] + plot_width * index / (len(years) - 1)

    def y_at(value: int) -> float:
        return margin["top"] + plot_height * (1 - value / top)

    lines = []
    for position, item in enumerate(series):
        confirmed = [(x_at(i), y_at(row["confirmed_count"])) for i, row in enumerate(item["years"])]
        total = [(x_at(i), y_at(row["confirmed_count"] + row["possible_count"]))
                 for i, row in enumerate(item["years"])]
        lines.append({
            "place_type": item["place_type"],
            "colour": SERIES_COLOURS[position % len(SERIES_COLOURS)],
            "confirmed_points": " ".join(f"{x:.1f},{y:.1f}" for x, y in confirmed),
            "total_points": " ".join(f"{x:.1f},{y:.1f}" for x, y in total),
        })
    return {
        "width": CHART_WIDTH,
        "height": CHART_HEIGHT,
        "left": margin["left"],
        "right": CHART_WIDTH - margin["right"],
        "bottom": CHART_HEIGHT - margin["bottom"],
        "y_ticks": [{"value": value, "y": round(y_at(value), 1)} for value in range(0, top + 1, step)],
        "x_labels": [{"year": year, "x": round(x_at(i), 1)} for i, year in enumerate(years) if i % 2 == 0 or i == len(years) - 1],
        "lines": lines,
    }


@bp.get("/reports")
def reports_page():
    neighbourhoods = db.fetch_all("core/list_neighbourhoods")
    chosen = _chosen_neighbourhood(neighbourhoods)

    trend = None
    chart = None
    if chosen is not None:
        trend = _type_series(db.fetch_all("reports/type_trend", neighbourhood_id=chosen["neighbourhood_id"]))
        if trend:
            chart = _line_chart(trend)

    return render_template(
        "reports/index.html",
        neighbourhoods=neighbourhoods,
        chosen=chosen,
        trend=trend,
        chart=chart,
        limit=MOST_REMEMBERED_LIMIT,
        remembered=db.fetch_all("reports/most_remembered", limit=MOST_REMEMBERED_LIMIT),
        unsourced=db.fetch_all("reports/places_without_verified_source"),
    )
