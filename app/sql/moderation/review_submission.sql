-- feature: moderation
-- category: DML
-- description: Approve or reject a submission with an optional note; the triggers check the reviewer, stamp the time and write the log entry.
--
-- Parameters
--   :submission_id   the submission being decided
--   :decision        'approved' or 'rejected'
--   :reviewer_id     the curator or admin deciding
--   :note            note to the submitter; NULL or blank = no note
UPDATE submission
SET status      = :decision,
    reviewed_by = :reviewer_id,
    review_note = nullif(btrim(:note::text), '')
WHERE submission_id = :submission_id
RETURNING submission_id,
          status,
          reviewed_at;
