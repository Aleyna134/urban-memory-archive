"""Submitting memories and sources about places, and reading them back."""
from __future__ import annotations

import uuid
from pathlib import Path

import psycopg
from flask import (Blueprint, abort, current_app, flash, g, redirect, render_template, request,
                   send_from_directory, url_for)
from werkzeug.utils import secure_filename

from .. import db
from ..auth import login_required
from ..errors import describe

bp = Blueprint("submissions", __name__)

KINDS = {
    "memory": "Memory",
    "oral_account": "Oral account",
    "photo": "Photo",
    "document": "Document",
    "newspaper_clipping": "Newspaper clipping",
}
ALLOWED_EXTENSIONS = {".jpg", ".jpeg", ".png", ".gif", ".webp", ".pdf", ".txt"}
IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".gif", ".webp"}


def _place_ids(form) -> list[int]:
    """The chosen place ids in the order posted, without repeats; non-numbers are skipped."""
    ids = []
    for raw in form.getlist("place_id"):
        if raw.strip().isdecimal():
            ids.append(int(raw))
    return list(dict.fromkeys(ids))


def _viewer_id() -> int | None:
    return g.user["user_id"] if g.user is not None else None


def _chosen_places(place_ids: list[int]) -> list[dict]:
    return db.fetch_all("submissions/list_places_by_ids", place_ids=place_ids,
                        viewer_id=_viewer_id())


def _form_page(error: str | None = None):
    source = request.form if request.method == "POST" else request.args
    return render_template(
        "submissions/new.html", form=source, error=error, kinds=KINDS,
        chosen_places=_chosen_places(_place_ids(source)),
    )


def _save_upload(upload) -> tuple[str | None, str | None]:
    """Store an uploaded file under a unique name; returns (stored name, error)."""
    if upload is None or not upload.filename:
        return None, None
    safe_name = secure_filename(upload.filename)
    extension = Path(safe_name).suffix.lower()
    if extension not in ALLOWED_EXTENSIONS:
        allowed = ", ".join(sorted(e.lstrip(".") for e in ALLOWED_EXTENSIONS))
        return None, f"That file type is not accepted. Allowed types: {allowed}."
    stored_name = f"{uuid.uuid4().hex}{extension}"
    upload.save(Path(current_app.config["UPLOAD_FOLDER"]) / stored_name)
    return stored_name, None


def _delete_upload(stored_name: str | None) -> None:
    if stored_name:
        (Path(current_app.config["UPLOAD_FOLDER"]) / stored_name).unlink(missing_ok=True)


@bp.route("/submissions/new", methods=["GET", "POST"])
@login_required
def new_submission():
    if request.method == "GET":
        return _form_page()
    form = request.form
    place_ids = _place_ids(form)
    if not place_ids:
        return _form_page("Choose at least one place the submission is about.")
    stored_name, upload_error = _save_upload(request.files.get("file"))
    if upload_error:
        return _form_page(upload_error)
    try:
        with db.transaction() as conn:
            submission = db.fetch_one(
                "submissions/insert_submission", conn=conn, submitted_by=g.user["user_id"],
                kind=form.get("kind"), title=form.get("title", ""), body=form.get("body", ""),
                file_path=stored_name,
                source_date_earliest=form.get("source_date_earliest", ""),
                source_date_latest=form.get("source_date_latest", ""),
            )
            for place_id in place_ids:
                db.execute("submissions/link_place", conn=conn,
                           submission_id=submission["submission_id"], place_id=place_id)
    except psycopg.Error as error:
        _delete_upload(stored_name)
        return _form_page(describe(error))
    flash("Thank you. Your submission was saved and awaits review by a curator.", "success")
    return redirect(url_for("submissions.my_submissions"))


@bp.get("/submissions/mine")
@login_required
def my_submissions():
    rows = db.fetch_all("submissions/list_my_submissions", user_id=g.user["user_id"])
    return render_template("submissions/mine.html", submissions=rows, kinds=KINDS)


def _visible_submission(submission_id: int) -> dict:
    """The submission, or 404 unless the viewer may see it.

    An approved submission is public; any other is visible to its submitter
    and to curators and admins. Its linked places are filtered by the query
    for the same viewer.
    """
    submission = db.fetch_one("submissions/get_submission", submission_id=submission_id,
                              viewer_id=_viewer_id())
    if submission is None:
        abort(404)
    if submission["status"] != "approved":
        user = g.user
        if user is None or (user["user_id"] != submission["submitted_by"]
                            and user["role"] not in ("curator", "admin")):
            abort(404)
    return submission


@bp.get("/submissions/<int:submission_id>")
def show_submission(submission_id: int):
    submission = _visible_submission(submission_id)
    extension = Path(submission["file_path"] or "").suffix.lower()
    return render_template("submissions/detail.html", submission=submission, kinds=KINDS,
                           is_image=extension in IMAGE_EXTENSIONS)


@bp.get("/submissions/<int:submission_id>/file")
def submission_file(submission_id: int):
    submission = _visible_submission(submission_id)
    if not submission["file_path"]:
        abort(404)
    return send_from_directory(current_app.config["UPLOAD_FOLDER"], submission["file_path"])
