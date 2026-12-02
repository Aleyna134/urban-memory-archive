-- feature: moderation
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Approve or reject a submission with an optional note; the triggers check the reviewer, stamp the time and write the log entry.
--
-- Parameters
--   :submission_id   the submission being decided
--   :decision        'approved' or 'rejected'
--   :reviewer_id     the curator or admin deciding
--   :note            note to the submitter; NULL or blank = no note
--
-- Result: one row when the submission exists, no row when it does not
--   submission_id, status, reviewed_at
--
-- This is the whole decision: one UPDATE. Everything else is done by the
-- triggers on submission (db/migrations/002_contributions.sql):
--   submission_review_before   refuses the change unless the row is still
--                              pending (CheckViolation) and the reviewer is an
--                              active curator or admin (InsufficientPrivilege),
--                              and sets reviewed_at to now()
--   submission_review_after    writes the submission_approved or
--                              submission_rejected entry, with the note, to
--                              moderation_log
-- The application therefore inserts no log row of its own, and the WHERE has
-- no "status = 'pending'" test: a second decision must reach the trigger and
-- fail loudly, not silently update nothing. The trigger refuses any change to
-- a decided row's status, reviewer or note. Repeating exactly the same
-- decision (same outcome, reviewer and note, as after a double click) changes
-- nothing, so it is let through: no log row is written and the row is
-- returned as it already was, with its original reviewed_at.
--
-- A :decision other than 'approved' or 'rejected' is refused with a
-- CheckViolation: an unknown word by the CHECK on status, 'pending' by
-- submission_review_state_ck (a pending row has no reviewer).
--
-- reviewed_at in RETURNING is the value the BEFORE trigger stamped, because
-- RETURNING reports the row as it was stored. A blank note is stored as NULL
-- (nullif of the trimmed text), so "no note" has one representation.
UPDATE submission
SET status      = :decision,
    reviewed_by = :reviewer_id,
    review_note = nullif(btrim(:note::text), '')
WHERE submission_id = :submission_id
RETURNING submission_id,
          status,
          reviewed_at;
