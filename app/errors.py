"""Readable messages for errors raised by the database.

Integrity rules live in the database. Blueprints catch psycopg.Error around a
write and show describe(error) next to the form instead of repeating the rule
in Python.
"""
from __future__ import annotations

import psycopg
from psycopg import errors

CONSTRAINT_MESSAGES = {
    "place_name_no_overlap":
        "This place already has a primary name that is certain in that period. "
        "Adjust the dates, or mark the name as an alias.",
    "place_address_no_overlap":
        "This place already has an address that is certain in that period.",
    "place_type_assignment_no_overlap":
        "This place already has a type that is certain in that period.",
    "app_user_username_uq": "That username is already taken.",
    "app_user_email_uq": "That e-mail address is already registered.",
    "app_user_email_check": "Enter a valid e-mail address.",
    "app_user_username_check": "A username cannot be empty or contain spaces.",
    "place_type_code_check":
        "A type code starts with a lowercase letter and contains only lowercase "
        "letters, digits and underscores (2–31 characters).",
    "place_type_name_check": "Enter a name for the place type.",
    "place_type_code_key": "A place type with that code already exists.",
    "submission_has_content_ck": "A submission needs a text, an uploaded file, or both.",
    "submission_source_date_ck": "The earliest source date is after the latest one.",
    "collection_place_pkey": "That place is already in the collection.",
    "collection_title_check": "Enter a title for the collection.",
    "duplicate_dismissal_pkey": "That pair has already been dismissed.",
}

PERIOD_MESSAGE = (
    "The period is not valid. An exact period needs a start date and either an "
    "end date after it or 'still open'. In an uncertain period each earliest "
    "date must not be after its latest date, the start must come before the "
    "end, and a period that is still open has no end dates. Dates known to the "
    "day at both ends must be entered as an exact period."
)


def describe(error: psycopg.Error) -> str:
    constraint = error.diag.constraint_name
    if constraint in CONSTRAINT_MESSAGES:
        return CONSTRAINT_MESSAGES[constraint]
    if constraint and (constraint.endswith("_period_ck") or constraint == "place_lifetime_ck"):
        return PERIOD_MESSAGE
    if isinstance(error, errors.InvalidDatetimeFormat | errors.DatetimeFieldOverflow):
        return "Enter dates as YYYY-MM-DD."
    if isinstance(error, errors.DataException) and "range lower bound" in str(error):
        return "The start date must be before the end date."
    if isinstance(error, errors.InvalidTextRepresentation):
        return f"A value has the wrong type: {error.diag.message_primary}"
    if isinstance(error, errors.InsufficientPrivilege):
        return "Your role does not allow this action."
    if isinstance(error, errors.NotNullViolation) and error.diag.column_name:
        return f"A required value is missing: {error.diag.column_name.replace('_', ' ')}."
    if isinstance(error, errors.ForeignKeyViolation) and error.diag.constraint_name:
        return "This record is still referenced by other records, or refers to one that does not exist."
    message = error.diag.message_primary or str(error)
    return message[:1].upper() + message[1:] + ("" if message.endswith(".") else ".")
