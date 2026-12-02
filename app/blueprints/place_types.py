"""Admin pages for place types and their subtype detail fields."""
from __future__ import annotations

import psycopg
from flask import Blueprint, abort, flash, g, redirect, render_template, request, url_for

from .. import db
from ..auth import role_required
from ..errors import describe

bp = Blueprint("place_types", __name__)


def _list_page(form, error=None):
    return render_template("place_types/list.html",
                           types=db.fetch_all("place_types/list_types"),
                           form=form, error=error)


def _type_page(place_type_id: int, error=None):
    place_type = db.fetch_one("place_types/get_type", place_type_id=place_type_id)
    if place_type is None:
        abort(404)
    return render_template(
        "place_types/detail.html",
        place_type=place_type,
        fields=db.fetch_all("place_types/list_type_fields", place_type_id=place_type_id),
        available=db.fetch_all("place_types/list_available_fields", place_type_id=place_type_id),
        error=error,
    )


@bp.get("/place-types")
@role_required("admin")
def list_types():
    return _list_page({})


@bp.post("/place-types")
@role_required("admin")
def add_type():
    form = request.form
    try:
        created = db.fetch_one("place_types/insert_type",
                               code=form.get("code", "").strip(),
                               name=form.get("name", "").strip())
    except psycopg.Error as error:
        return _list_page(form, describe(error))
    flash(f"Place type {form.get('name', '').strip()} was added.", "success")
    return redirect(url_for("place_types.show_type", place_type_id=created["place_type_id"]))


@bp.get("/place-types/<int:place_type_id>")
@role_required("admin")
def show_type(place_type_id: int):
    return _type_page(place_type_id)


@bp.post("/place-types/<int:place_type_id>/rename")
@role_required("admin")
def rename_type(place_type_id: int):
    try:
        renamed = db.fetch_one("place_types/rename_type", place_type_id=place_type_id,
                               name=request.form.get("name", "").strip())
    except psycopg.Error as error:
        return _type_page(place_type_id, describe(error))
    if renamed is None:
        abort(404)
    flash("The place type was renamed.", "success")
    return redirect(url_for("place_types.show_type", place_type_id=place_type_id))


@bp.post("/place-types/<int:place_type_id>/active")
@role_required("admin")
def set_active(place_type_id: int):
    changed = db.fetch_one("place_types/set_type_active", place_type_id=place_type_id,
                           is_active=request.form.get("is_active") == "yes")
    if changed is None:
        abort(404)
    flash(f"{changed['name']} was {'activated' if changed['is_active'] else 'deactivated'}.", "success")
    return redirect(url_for("place_types.show_type", place_type_id=place_type_id))


@bp.post("/place-types/<int:place_type_id>/fields")
@role_required("admin")
def add_field(place_type_id: int):
    try:
        field_id = int(request.form.get("field_id", ""))
    except ValueError:
        return _type_page(place_type_id, "Choose a field from the list.")
    try:
        added = db.fetch_one("place_types/add_detail_field", place_type_id=place_type_id,
                             field_id=field_id, actor_id=g.user["user_id"])
    except psycopg.Error as error:
        return _type_page(place_type_id, describe(error))
    flash(f"The field was added to {added['detail_table']}.", "success")
    return redirect(url_for("place_types.show_type", place_type_id=place_type_id))
