"""The curators' queue: approve or reject pending submissions and places."""
from __future__ import annotations

from datetime import timedelta

import psycopg
from flask import Blueprint, flash, g, redirect, render_template, request, url_for

from .. import db
from ..auth import role_required
from ..errors import describe
from .submissions import KINDS

bp = Blueprint("moderation", __name__, url_prefix="/moderation")

RECENT_DECISIONS = 30


@bp.app_template_filter("age")
def format_age(age: timedelta) -> str:
    """A waiting time as whole days, or as hours (or minutes) when under a day."""
    if age.days >= 1:
        return f"{age.days} day{'s' if age.days != 1 else ''}"
    hours = int(age.total_seconds() // 3600)
    if hours >= 1:
        return f"{hours} hour{'s' if hours != 1 else ''}"
    minutes = int(age.total_seconds() // 60)
    return f"{minutes} minute{'s' if minutes != 1 else ''}"


def _kind_filter() -> str | None:
    kind = request.values.get("kind")
    return kind if kind in KINDS else None


def _back_to_queue():
    return redirect(url_for("moderation.queue", kind=_kind_filter()))


@bp.get("")
@role_required("curator", "admin")
def queue():
    kind = _kind_filter()
    return render_template(
        "moderation/queue.html",
        counts=db.fetch_one("moderation/queue_counts"),
        submissions=db.fetch_all("moderation/list_pending_submissions", kind=kind),
        places=db.fetch_all("moderation/list_pending_places"),
        decisions=db.fetch_all("moderation/list_recent_decisions", limit=RECENT_DECISIONS),
        kinds=KINDS,
        kind=kind,
    )


@bp.post("/submissions/<int:submission_id>")
@role_required("curator", "admin")
def decide_submission(submission_id: int):
    try:
        decided = db.fetch_one(
            "moderation/review_submission",
            submission_id=submission_id,
            decision=request.form.get("decision", ""),
            reviewer_id=g.user["user_id"],
            note=request.form.get("note", ""),
        )
    except psycopg.Error as error:
        flash(describe(error), "error")
    else:
        if decided is None:
            flash("That submission does not exist.", "error")
        else:
            flash(f"Submission {submission_id} was {decided['status']}.", "success")
    return _back_to_queue()


@bp.post("/places/<int:place_id>")
@role_required("curator", "admin")
def decide_place(place_id: int):
    try:
        decided = db.fetch_one(
            "moderation/review_place",
            place_id=place_id,
            decision=request.form.get("decision", ""),
            reviewer_id=g.user["user_id"],
        )
    except psycopg.Error as error:
        flash(describe(error), "error")
    else:
        if decided is None:
            flash("That place does not exist or has been merged into another place.", "error")
        else:
            flash(f"Place {place_id} was {decided['review_status']}.", "success")
    return _back_to_queue()
