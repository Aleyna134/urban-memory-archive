"""Collections of places curated for the public, and the predefined report views."""
from __future__ import annotations

import psycopg
from flask import Blueprint, abort, flash, g, redirect, render_template, request, url_for
from psycopg import errors

from .. import db
from ..auth import role_required
from ..errors import describe

bp = Blueprint("collections", __name__)

NOT_ALLOWED = "Only an active curator or admin can change collections. Nothing was saved."


class _NotAllowed(Exception):
    """The database wrote nothing because the acting user may not change collections."""


def _is_staff() -> bool:
    return g.user is not None and g.user["role"] in ("curator", "admin")


def _place_ids(form) -> list[int]:
    """The chosen place ids in the order posted, without repeats; non-numbers are skipped."""
    ids = [int(raw) for raw in form.getlist("place_id") if raw.strip().isdecimal()]
    return list(dict.fromkeys(ids))


@bp.get("/collections")
def list_collections():
    return render_template(
        "collections/list.html",
        collections=db.fetch_all("collections/list_published"),
        report_views=db.fetch_all("collections/list_report_views"),
    )


@bp.get("/collections/<int:collection_id>")
def show_collection(collection_id: int):
    collection = db.fetch_one("collections/get_collection", collection_id=collection_id)
    staff = _is_staff()
    if collection is None or (not collection["is_published"] and not staff):
        abort(404)
    places = db.fetch_all("collections/list_collection_places",
                          collection_id=collection_id, public_only=not staff)
    return render_template("collections/detail.html", collection=collection, places=places,
                           staff=staff)


@bp.get("/collections/reports/<view_code>")
def show_report_view(view_code: str):
    try:
        rows = db.fetch_all("collections/read_report_view", view_code=view_code)
    except (errors.ObjectNotInPrerequisiteState, errors.UndefinedObject):
        abort(404)
    status = next((view for view in db.fetch_all("collections/list_report_views")
                   if view["view_code"] == view_code), None)
    if status is None:
        abort(404)
    return render_template("collections/report.html", view=status, rows=[r["row"] for r in rows])


# --- curator screens ----------------------------------------------------------------

@bp.route("/collections/manage", methods=["GET", "POST"])
@role_required("curator", "admin")
def manage_collections():
    form = request.form
    if request.method == "POST":
        try:
            created = db.fetch_one("collections/insert_collection",
                                   title=form.get("title", ""),
                                   description=form.get("description", ""),
                                   created_by=g.user["user_id"])
        except psycopg.Error as error:
            flash(describe(error), "error")
        else:
            if created is None:
                flash(NOT_ALLOWED, "error")
            else:
                flash("The collection was created. Add places to it and publish it when it is "
                      "ready.", "success")
                return redirect(url_for("collections.edit_collection",
                                        collection_id=created["collection_id"]))
    return render_template("collections/manage.html",
                           collections=db.fetch_all("collections/list_all"), form=form)


@bp.post("/collections/<int:collection_id>/publish")
@role_required("curator", "admin")
def publish_collection(collection_id: int):
    wanted = request.form.get("is_published") == "yes"
    changed = db.fetch_one("collections/set_published", collection_id=collection_id,
                           is_published=wanted, actor_id=g.user["user_id"])
    if changed is None:
        flash("Nothing was changed. The collection is already in that state.", "info")
    elif changed["is_published"]:
        flash(f"\"{changed['title']}\" is now public.", "success")
    else:
        flash(f"\"{changed['title']}\" is no longer public.", "success")
    return redirect(url_for("collections.manage_collections"))


def _edit_page(collection_id: int, error: str | None = None):
    """The edit page; a posted form (after a refusal) refills the fields and the chosen places."""
    collection = db.fetch_one("collections/get_collection", collection_id=collection_id)
    if collection is None:
        abort(404)
    page = render_template(
        "collections/edit.html", collection=collection, form=request.form, error=error,
        places=db.fetch_all("collections/list_collection_places",
                            collection_id=collection_id, public_only=False),
        chosen_places=db.fetch_all("submissions/list_places_by_ids",
                                   place_ids=_place_ids(request.form),
                                   viewer_id=g.user["user_id"]),
    )
    return page, (400 if error else 200)


@bp.route("/collections/<int:collection_id>/edit", methods=["GET", "POST"])
@role_required("curator", "admin")
def edit_collection(collection_id: int):
    if request.method == "GET":
        return _edit_page(collection_id)
    try:
        count = db.execute("collections/update_collection", collection_id=collection_id,
                           title=request.form.get("title", ""),
                           description=request.form.get("description", ""))
    except psycopg.Error as error:
        return _edit_page(collection_id, describe(error))
    if count == 0:
        abort(404)
    flash("The collection was saved.", "success")
    return redirect(url_for("collections.edit_collection", collection_id=collection_id))


@bp.post("/collections/<int:collection_id>/places")
@role_required("curator", "admin")
def add_places(collection_id: int):
    place_ids = _place_ids(request.form)
    if not place_ids:
        return _edit_page(collection_id, "Search for a place and choose it first.")
    try:
        with db.transaction() as conn:
            for place_id in place_ids:
                added = db.execute("collections/add_place", conn=conn,
                                   collection_id=collection_id, place_id=place_id,
                                   note=request.form.get("note", ""),
                                   added_by=g.user["user_id"])
                if added == 0:
                    # Leaving the block with an exception rolls back every place
                    # added before this one.
                    raise _NotAllowed
    except _NotAllowed:
        return _edit_page(collection_id, NOT_ALLOWED)
    except psycopg.Error as error:
        return _edit_page(collection_id, describe(error))
    flash("The place was added." if len(place_ids) == 1 else "The places were added.", "success")
    return redirect(url_for("collections.edit_collection", collection_id=collection_id))


@bp.post("/collections/<int:collection_id>/places/<int:place_id>/note")
@role_required("curator", "admin")
def change_note(collection_id: int, place_id: int):
    count = db.execute("collections/update_place_note", collection_id=collection_id,
                       place_id=place_id, note=request.form.get("note", ""))
    flash("The note was saved." if count else "That place is not in the collection.",
          "success" if count else "error")
    return redirect(url_for("collections.edit_collection", collection_id=collection_id))


@bp.post("/collections/<int:collection_id>/places/<int:place_id>/remove")
@role_required("curator", "admin")
def remove_place(collection_id: int, place_id: int):
    count = db.execute("collections/remove_place", collection_id=collection_id, place_id=place_id)
    flash("The place was removed from the collection." if count
          else "That place is not in the collection.", "success" if count else "error")
    return redirect(url_for("collections.edit_collection", collection_id=collection_id))


# --- report views, admin -----------------------------------------------------------

REPORT_VIEW_ACTIONS = {
    "publish": ("collections/publish_report_view", "was published"),
    "refresh": ("collections/refresh_report_view", "was refreshed"),
    "drop": ("collections/drop_report_view", "was dropped"),
}


@bp.get("/admin/report-views")
@role_required("admin")
def manage_report_views():
    return render_template("collections/report_views.html",
                           report_views=db.fetch_all("collections/list_report_views"))


@bp.post("/admin/report-views/<view_code>/<action>")
@role_required("admin")
def change_report_view(view_code: str, action: str):
    if action not in REPORT_VIEW_ACTIONS:
        abort(404)
    query, done = REPORT_VIEW_ACTIONS[action]
    try:
        db.execute(query, view_code=view_code, actor_id=g.user["user_id"])
    except psycopg.Error as error:
        flash(describe(error), "error")
    else:
        flash(f"The report view {done}.", "success")
    return redirect(url_for("collections.manage_report_views"))
