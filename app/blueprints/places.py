"""Adding and editing a place with its name, address and type history."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Callable

import psycopg
from flask import Blueprint, abort, flash, g, redirect, render_template, request, url_for

from .. import db
from ..auth import login_required
from ..errors import describe
from ..periods import form_values, posted_values, read_period

bp = Blueprint("places", __name__)

PERIOD_PREFIXES = ("lifetime_", "name_", "address_", "type_")


def _text(form, key: str) -> str | None:
    """A posted value without surrounding spaces; None when empty."""
    return (form.get(key) or "").strip() or None


def _name_params(form) -> dict:
    return {"name": _text(form, "name"), "is_primary": "alias" not in form}


def _address_params(form) -> dict:
    return {
        "neighbourhood_id": _text(form, "neighbourhood_id"),
        "latitude": _text(form, "latitude"),
        "longitude": _text(form, "longitude"),
        "address_text": form.get("address_text", ""),
    }


def _type_params(form) -> dict:
    return {"place_type_id": _text(form, "place_type_id")}


@dataclass(frozen=True)
class HistoryKind:
    """One of the three history tables of a place and the queries that serve it."""
    label: str
    prefix: str
    id_param: str
    get: str
    insert: str
    update: str
    delete: str
    params: Callable[[object], dict]


KINDS = {
    "names": HistoryKind("name", "name_", "place_name_id", "places/get_name",
                         "places/insert_name", "places/update_name", "places/delete_name",
                         _name_params),
    "addresses": HistoryKind("address", "address_", "place_address_id", "places/get_address",
                             "places/insert_address", "places/update_address",
                             "places/delete_address", _address_params),
    "types": HistoryKind("type", "type_", "place_type_assignment_id", "places/get_type",
                         "places/insert_type", "places/update_type", "places/delete_type",
                         _type_params),
}


def may_edit_place(user, created_by, review_status: str) -> bool:
    """Curators and admins edit any place; a contributor edits their own while it is pending."""
    if user["role"] in ("curator", "admin"):
        return True
    return created_by == user["user_id"] and review_status == "pending"


def _place_for_editing(place_id: int) -> dict:
    """The place, or 404; 403 unless the current user may edit it.

    A merged place passes for a curator on purpose: the database rejects the
    write and the page shows its message.
    """
    place = db.fetch_one("places/get_place", place_id=place_id)
    if place is None:
        abort(404)
    if not may_edit_place(g.user, place["created_by"], place["review_status"]):
        abort(403)
    return place


def _to_target_when_merged(place: dict):
    if place["status"] == "merged":
        flash("This place was merged into another one; its history is on that place.", "info")
        return redirect(f"/places/{place['merged_into_id']}")
    return None


def _lookups() -> dict:
    return {
        "neighbourhoods": db.fetch_all("core/list_neighbourhoods"),
        "place_types": db.fetch_all("core/list_place_types", include_inactive=False),
    }


def _posted_periods(form) -> dict:
    return {prefix: posted_values(form, prefix) for prefix in PERIOD_PREFIXES}


def _edit_page(place: dict, failed: str | None = None, error: str | None = None):
    """The edit page. After a failed write `failed` names the section whose
    input is shown again from the request, with `error` next to the page title."""
    place_id = place["place_id"]
    form = request.form if failed else {}
    period_values = _posted_periods(form) if failed else {}
    if failed != "lifetime":
        period_values["lifetime_"] = form_values(place)
    details = []
    if place["current_place_type_id"] is not None:
        details = db.fetch_all("place_types/get_place_details", place_id=place_id,
                               place_type_id=place["current_place_type_id"])
    return render_template(
        "places/edit.html",
        place=place,
        names=db.fetch_all("places/list_names", place_id=place_id),
        addresses=db.fetch_all("places/list_addresses", place_id=place_id),
        types=db.fetch_all("places/list_types", place_id=place_id),
        details=details,
        form=form, failed=failed, error=error, period_values=period_values,
        **_lookups(),
    )


def _new_page(error: str | None = None):
    form = request.form
    return render_template("places/new.html", form=form, error=error,
                           period_values=_posted_periods(form) if form else {},
                           **_lookups())


@bp.route("/places/new", methods=["GET", "POST"])
@login_required
def new_place():
    if request.method == "GET":
        return _new_page()
    form = request.form
    same_period = "same_period" in form
    lifetime = read_period(form, "lifetime_")

    def period_for(prefix: str) -> dict:
        return lifetime if same_period else read_period(form, prefix)

    try:
        with db.transaction() as conn:
            place = db.fetch_one("places/insert_place", conn=conn, created_by=g.user["user_id"],
                                 description=form.get("description", ""), **lifetime)
            place_id = place["place_id"]
            db.fetch_one("places/insert_name", conn=conn, place_id=place_id,
                         created_by=g.user["user_id"], **_name_params(form), **period_for("name_"))
            db.fetch_one("places/insert_address", conn=conn, place_id=place_id,
                         created_by=g.user["user_id"], **_address_params(form),
                         **period_for("address_"))
            db.fetch_one("places/insert_type", conn=conn, place_id=place_id,
                         created_by=g.user["user_id"], **_type_params(form), **period_for("type_"))
    except psycopg.Error as error:
        return _new_page(describe(error))
    flash("The place was added. It is visible to you now and awaits review by a curator.",
          "success")
    return redirect(url_for("places.edit_place", place_id=place_id))


@bp.get("/places/mine")
@login_required
def my_places():
    rows = db.fetch_all("places/list_my_places", user_id=g.user["user_id"])
    places = [
        {**row, "editable": row["status"] != "merged"
         and may_edit_place(g.user, g.user["user_id"], row["review_status"])}
        for row in rows
    ]
    return render_template("places/mine.html", places=places)


@bp.get("/places/<int:place_id>/edit")
@login_required
def edit_place(place_id: int):
    place = _place_for_editing(place_id)
    return _to_target_when_merged(place) or _edit_page(place)


@bp.post("/places/<int:place_id>/edit")
@login_required
def save_place(place_id: int):
    place = _place_for_editing(place_id)
    try:
        db.fetch_one("places/update_place", place_id=place_id,
                     description=request.form.get("description", ""),
                     **read_period(request.form, "lifetime_"))
    except psycopg.Error as error:
        return _edit_page(place, "lifetime", describe(error))
    flash("The lifetime and description were saved.", "success")
    return redirect(url_for("places.edit_place", place_id=place_id))


@bp.post("/places/<int:place_id>/details")
@login_required
def save_details(place_id: int):
    place = _place_for_editing(place_id)
    type_id = place["current_place_type_id"]
    if type_id is None:
        abort(404)
    fields = db.fetch_all("place_types/get_place_details", place_id=place_id,
                          place_type_id=type_id)
    try:
        with db.transaction() as conn:
            for field in fields:
                key = f"detail_{field['field_id']}"
                if key in request.form:
                    db.execute("place_types/set_place_detail", conn=conn, place_id=place_id,
                               place_type_id=type_id, field_id=field["field_id"],
                               value=_text(request.form, key))
    except psycopg.Error as error:
        return _edit_page(place, "details", describe(error))
    flash("The details were saved.", "success")
    return redirect(url_for("places.edit_place", place_id=place_id))


@bp.post("/places/<int:place_id>/<any(names,addresses,types):kind>")
@login_required
def add_row(place_id: int, kind: str):
    place = _place_for_editing(place_id)
    spec = KINDS[kind]
    try:
        db.fetch_one(spec.insert, place_id=place_id, created_by=g.user["user_id"],
                     **spec.params(request.form), **read_period(request.form, spec.prefix))
    except psycopg.Error as error:
        return _edit_page(place, kind, describe(error))
    flash(f"The {spec.label} was added.", "success")
    return redirect(url_for("places.edit_place", place_id=place_id))


def _row_page(place_id: int, kind: str, row: dict, error: str | None = None):
    spec = KINDS[kind]
    form = request.form if error else {}
    periods = posted_values(form, spec.prefix) if error else form_values(row)
    return render_template("places/row_edit.html", place_id=place_id, kind=kind, spec=spec,
                           row=row, form=form, error=error,
                           period_values={spec.prefix: periods}, **_lookups())


def _row_or_404(place_id: int, kind: str, row_id: int) -> dict:
    spec = KINDS[kind]
    row = db.fetch_one(spec.get, place_id=place_id, **{spec.id_param: row_id})
    if row is None:
        abort(404)
    return row


@bp.route("/places/<int:place_id>/<any(names,addresses,types):kind>/<int:row_id>/edit",
          methods=["GET", "POST"])
@login_required
def edit_row(place_id: int, kind: str, row_id: int):
    place = _place_for_editing(place_id)
    spec = KINDS[kind]
    row = _row_or_404(place_id, kind, row_id)
    if request.method == "GET":
        return _to_target_when_merged(place) or _row_page(place_id, kind, row)
    try:
        db.fetch_one(spec.update, place_id=place_id, **{spec.id_param: row_id},
                     **spec.params(request.form), **read_period(request.form, spec.prefix))
    except psycopg.Error as error:
        return _row_page(place_id, kind, row, describe(error))
    flash(f"The {spec.label} was saved.", "success")
    return redirect(url_for("places.edit_place", place_id=place_id))


@bp.post("/places/<int:place_id>/<any(names,addresses,types):kind>/<int:row_id>/delete")
@login_required
def delete_row(place_id: int, kind: str, row_id: int):
    _place_for_editing(place_id)
    spec = KINDS[kind]
    try:
        removed = db.fetch_one(spec.delete, place_id=place_id, **{spec.id_param: row_id})
    except psycopg.Error as error:
        flash(describe(error), "error")
        return redirect(url_for("places.edit_place", place_id=place_id))
    if removed is None:
        abort(404)
    flash(f"The {spec.label} was removed.", "success")
    return redirect(url_for("places.edit_place", place_id=place_id))
