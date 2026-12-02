"""Maintenance for admins: moderation log partitions and the managed indexes."""
from __future__ import annotations

import psycopg
from flask import Blueprint, abort, flash, g, redirect, render_template, request, url_for
from psycopg import errors

from .. import db
from ..auth import role_required
from ..errors import describe

bp = Blueprint("admin", __name__)

ROW_LIMIT = 200

# The demonstration query that shows the effect of each managed index.
PLAN_QUERIES = {
    "place_name_trgm": "admin/explain_place_name_trgm",
    "place_address_neighbourhood": "admin/explain_place_address_neighbourhood",
    "place_possible_period": "admin/explain_place_possible_period",
    "submission_status": "admin/explain_submission_status",
}


def _year(text: str | None) -> int | None:
    """The text as a whole number, or None when it is not one."""
    try:
        return int((text or "").strip())
    except ValueError:
        return None


@bp.get("/admin/partitions")
@role_required("admin")
def partitions():
    year_text = request.args.get("year", "").strip()
    year = _year(year_text) if year_text else None
    log_error = None
    if year_text and (year is None or not 2000 <= year <= 2100):
        year = None
        log_error = "Enter the year as a whole number between 2000 and 2100."
    log = db.fetch_all("admin/list_log", year=year, limit=ROW_LIMIT)
    return render_template(
        "admin/partitions.html",
        partitions=db.fetch_all("admin/list_partitions"),
        next_year=request.args.get("new_year") or db.fetch_one("admin/next_partition_year")["next_year"],
        log=log, log_year=year_text, log_error=log_error, row_limit=ROW_LIMIT,
    )


@bp.post("/admin/partitions")
@role_required("admin")
def create_partition():
    year_text = request.form.get("year", "").strip()
    year = _year(year_text)
    if year is None:
        flash("Enter the year as a whole number, for example 2027.", "error")
        return redirect(url_for("admin.partitions", new_year=year_text))
    try:
        created = db.fetch_one("admin/create_partition", year=year, actor_id=g.user["user_id"])
    except psycopg.Error as error:
        flash(describe(error), "error")
        return redirect(url_for("admin.partitions", new_year=year))
    flash(f"Created the log partition {created['table_name']}.", "success")
    return redirect(url_for("admin.partitions"))


@bp.post("/admin/partitions/<year>/detach")
@role_required("admin")
def detach_partition(year: str):
    number = _year(year)
    if number is None:
        flash("Enter the year as a whole number.", "error")
        return redirect(url_for("admin.partitions"))
    try:
        detached = db.fetch_one("admin/detach_partition", year=number, actor_id=g.user["user_id"])
    except psycopg.Error as error:
        flash(describe(error), "error")
    else:
        flash(f"Detached {number} from the live log. Its entries are kept in "
              f"{detached['archive_table']}.", "success")
    return redirect(url_for("admin.partitions"))


@bp.get("/admin/partitions/<int:year>/archive")
@role_required("admin")
def archive(year: int):
    try:
        entries = db.fetch_all("admin/read_archive", year=year, limit=ROW_LIMIT)
    except errors.UndefinedTable:
        abort(404)
    return render_template("admin/archive.html", year=year, entries=entries, row_limit=ROW_LIMIT)


def _plans(index_code: str) -> dict | None:
    query = PLAN_QUERIES.get(index_code)
    if query is None:
        return None
    chosen = db.fetch_all(query)
    with db.transaction() as conn:
        db.fetch_one("admin/discourage_sequential_scans", conn=conn)
        discouraged = db.fetch_all(query, conn=conn)
    return {
        "chosen": "\n".join(row["QUERY PLAN"] for row in chosen),
        "discouraged": "\n".join(row["QUERY PLAN"] for row in discouraged),
    }


@bp.get("/admin/indexes")
@role_required("admin")
def indexes():
    rows = db.fetch_all("admin/list_indexes")
    return render_template("admin/indexes.html",
                           indexes=[{**row, "plans": _plans(row["index_code"])} for row in rows])


@bp.post("/admin/indexes/<index_code>/<action>")
@role_required("admin")
def change_index(index_code: str, action: str):
    if action not in ("create", "drop"):
        abort(404)
    try:
        db.execute(f"admin/{action}_index", index_code=index_code, actor_id=g.user["user_id"])
    except psycopg.Error as error:
        flash(describe(error), "error")
    else:
        flash(f"Index for {index_code.replace('_', ' ')} {'created' if action == 'create' else 'dropped'}.",
              "success")
    return redirect(url_for("admin.indexes"))
