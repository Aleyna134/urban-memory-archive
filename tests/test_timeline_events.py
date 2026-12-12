"""build_timeline: the rows of the place timeline query as dated points."""
from __future__ import annotations

import datetime as dt

from psycopg.types.range import Range

from app.blueprints.timeline import build_timeline


def day(text: str | None) -> dt.date | None:
    return dt.date.fromisoformat(text) if text else None


def row(kind: str, label: str = "", detail: str | None = None, exact=None,
        start=(None, None), end=(None, None), ongoing: bool = False) -> dict:
    """One row shaped like the result of timeline/place_timeline."""
    if exact is not None:
        return {
            "kind": kind, "label": label, "detail": detail,
            "valid_period": Range(day(exact[0]), day(exact[1]), "[)"),
            "start_earliest": None, "start_latest": None,
            "end_earliest": None, "end_latest": None,
            "is_ongoing": exact[1] is None,
        }
    return {
        "kind": kind, "label": label, "detail": detail, "valid_period": None,
        "start_earliest": day(start[0]), "start_latest": day(start[1]),
        "end_earliest": day(end[0]), "end_latest": day(end[1]),
        "is_ongoing": ongoing,
    }


def tones(point: dict) -> list[str]:
    return [event["tone"] for event in point["events"]]


def test_changes_on_the_same_day_are_one_point():
    timeline = build_timeline([
        row("lifetime", exact=("1990-01-01", None)),
        row("name", "Old Books", exact=("1990-01-01", "2013-05-01")),
        row("name", "New Cafe", exact=("2013-05-01", None)),
        row("type", "Bookstore", exact=("1990-01-01", "2013-05-01")),
        row("type", "Cafe", exact=("2013-05-01", None)),
    ])

    opened, changed, today = timeline["points"]
    assert (opened["year"], opened["when"], opened["marker"]) == ("1990", "1990-01-01", "exact")
    assert tones(opened) == ["opened"]
    assert opened["events"][0]["details"] == [
        {"label": "Name", "value": "Old Books"},
        {"label": "Type", "value": "Bookstore"},
    ]
    assert (changed["year"], changed["when"]) == ("2013", "2013-05-01")
    assert tones(changed) == ["renamed", "type-changed"]
    assert [(e["previous"], e["text"]) for e in changed["events"]] == [
        ("Old Books", "New Cafe"), ("Bookstore", "Cafe"),
    ]
    assert (today["year"], today["marker"], tones(today)) == ("Today", "open", ["open"])
    assert timeline["undated"] == []


def test_a_move_is_shown_from_the_old_address_to_the_new():
    timeline = build_timeline([
        row("lifetime", exact=("1980-01-01", "2000-01-01")),
        row("address", "Old street, Ulus", exact=("1980-01-01", "1992-03-01")),
        row("address", "New street, Kızılay", exact=("1992-03-01", "2000-01-01")),
    ])

    opened, moved, closed = timeline["points"]
    assert opened["events"][0]["details"] == [{"label": "Address", "value": "Old street, Ulus"}]
    assert tones(moved) == ["moved"]
    assert (moved["events"][0]["previous"], moved["events"][0]["text"]) == ("Old street, Ulus", "New street, Kızılay")
    assert (closed["year"], tones(closed)) == ("2000", ["closed"])


def test_uncertain_dates_are_windows_and_merge_when_alike():
    timeline = build_timeline([
        row("lifetime", start=("1960-01-01", "1969-12-31"), end=("2010-01-01", "2011-12-31")),
        row("name", "Cinema", start=("1960-01-01", "1969-12-31"), end=("2010-01-01", "2011-12-31")),
    ])

    opened, closed = timeline["points"]
    assert (opened["year"], opened["when"], opened["marker"]) == (
        "1960–1969", "sometime between 1960 and 1969", "uncertain")
    assert opened["events"][0]["details"] == [{"label": "Name", "value": "Cinema"}]
    assert (closed["year"], closed["when"], tones(closed)) == (
        "2010–2011", "sometime between 2010 and 2011", ["closed"])


def test_an_uncertain_window_that_is_not_whole_years_keeps_its_days():
    timeline = build_timeline([row("lifetime", start=("1975-03-01", "1975-06-30"), ongoing=True)])

    opened, today = timeline["points"]
    assert (opened["year"], opened["when"]) == ("1975", "sometime between 1975-03-01 and 1975-06-30")
    assert today["year"] == "Today"


def test_a_place_still_open_ends_with_today():
    timeline = build_timeline([row("lifetime", exact=("1985-09-01", None))])

    assert [(p["year"], p["when"], p["marker"]) for p in timeline["points"]] == [
        ("1985", "1985-09-01", "exact"),
        ("Today", None, "open"),
    ]


def test_a_place_without_changes_shows_only_its_opening_and_closing():
    timeline = build_timeline([
        row("lifetime", exact=("1970-01-01", "1990-01-01")),
        row("name", "Workshop Cafe", exact=("1970-01-01", "1990-01-01")),
        row("address", "Main street 1, Kızılay", exact=("1970-01-01", "1990-01-01")),
        row("type", "Cafe", exact=("1970-01-01", "1990-01-01")),
    ])

    opened, closed = timeline["points"]
    assert tones(opened) == ["opened"]
    assert [d["label"] for d in opened["events"][0]["details"]] == ["Name", "Address", "Type"]
    assert tones(closed) == ["closed"]
    assert timeline["undated"] == []


def test_rows_without_any_date_are_listed_as_undated():
    timeline = build_timeline([
        row("lifetime"),
        row("name", "Nameless"),
        row("name", "Other name", detail="alias"),
    ])

    assert timeline["points"] == []
    assert [(e["tone"], e["text"], e["note"]) for e in timeline["undated"]] == [
        ("opened", "", "period unknown"),
        ("named", "Nameless", "period unknown"),
        ("alias", "Other name", "period unknown"),
    ]


def test_a_known_opening_with_an_unknown_closing_says_so():
    timeline = build_timeline([row("lifetime", exact=("1950-01-01", "1960-01-01")),
                               row("type", "Arcade", start=("1950-01-01", "1950-01-01"))])

    assert [p["year"] for p in timeline["points"]] == ["1950", "1960"]
    assert [(e["tone"], e["note"]) for e in timeline["undated"]] == [("ended", "end date unknown")]
