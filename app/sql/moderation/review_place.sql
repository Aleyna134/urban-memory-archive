-- feature: moderation
-- category: DML
-- description: Approve or reject an active place; the triggers check the reviewer, stamp the time and write the log entry.
--
-- Parameters
--   :place_id      the place being decided
--   :decision      'approved' or 'rejected'
--   :reviewer_id   the curator or admin deciding
UPDATE place
SET review_status = :decision,
    reviewed_by   = :reviewer_id
WHERE place_id = :place_id
  AND status = 'active'
RETURNING place_id,
          review_status,
          reviewed_at;
