"""Merging a duplicate place into another, and the history of merges."""
from __future__ import annotations

import psycopg
from flask import Blueprint, abort, flash, g, redirect, render_template, request, url_for

from .. import db
from ..auth import role_required
from ..errors import describe

bp = Blueprint("merges", __name__, url_prefix="/merges")

LIST_LIMIT = 100


@bp.get("")
@role_required("curator", "admin")
def history():
    rows = db.fetch_all("merge/list_merges", limit=LIST_LIMIT)
    return render_template("merges/list.html", rows=rows, limit=LIST_LIMIT)


@bp.post("")
@role_required("curator", "admin")
def create():
    try:
        source_id = int(request.form["source_id"])
        target_id = int(request.form["target_id"])
    except (KeyError, ValueError):
        abort(400)
    note = request.form.get("note", "").strip() or None
    try:
        with db.transaction() as conn:
            row = db.fetch_one("merge/merge_places", conn=conn, source_id=source_id,
                               target_id=target_id, actor_id=g.user["user_id"], note=note)
    except psycopg.Error as error:
        flash(describe(error), "error")
        return redirect(f"/duplicates/{source_id}/{target_id}")
    flash("The places were merged.", "success")
    return redirect(url_for("merges.detail", merge_id=row["merge_id"]))


@bp.get("/<int:merge_id>")
@role_required("curator", "admin")
def detail(merge_id: int):
    merge = db.fetch_one("merge/get_merge", merge_id=merge_id)
    if merge is None:
        abort(404)
    outcome = db.fetch_all("merge/list_merge_outcome", merge_id=merge_id)
    return render_template("merges/detail.html", merge=merge, outcome=outcome,
                           snapshot=merge["source_snapshot"])
