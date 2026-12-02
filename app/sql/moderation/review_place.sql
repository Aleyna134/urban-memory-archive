-- feature: moderation
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Approve or reject an active place; the triggers check the reviewer, stamp the time and write the log entry.
--
-- Parameters
--   :place_id      the place being decided
--   :decision      'approved' or 'rejected'
--   :reviewer_id   the curator or admin deciding
--
-- Result: one row when an active place with that id exists, otherwise no row
--   place_id, review_status, reviewed_at
--
-- Places have no review note column; a note belongs to submissions only.
--
-- One UPDATE, as for submissions. The triggers on place
-- (db/migrations/002_contributions.sql) do the rest:
--   place_review_before   refuses the change unless the place is still pending
--                         (CheckViolation) and the reviewer is an active
--                         curator or admin (InsufficientPrivilege), and sets
--                         reviewed_at to now()
--   place_review_after    writes place_approved or place_rejected to
--                         moderation_log
-- There is no "review_status = 'pending'" test, so a second decision reaches
-- the trigger and fails instead of silently updating nothing. Repeating
-- exactly the same decision by the same reviewer changes nothing and is let
-- through: no log row is written and the original reviewed_at is returned.
--
-- status = 'active' is tested: a merged place is frozen and is no longer a
-- place of its own, so it cannot be reviewed. For a merged id the statement
-- updates nothing and returns no row (the merge-state trigger would refuse the
-- change anyway, but the WHERE keeps it from getting that far).
--
-- A :decision other than 'approved' or 'rejected' is refused with a
-- CheckViolation, by the CHECK on review_status or, for 'pending', by
-- place_review_state_ck.
UPDATE place
SET review_status = :decision,
    reviewed_by   = :reviewer_id
WHERE place_id = :place_id
  AND status = 'active'
RETURNING place_id,
          review_status,
          reviewed_at;
