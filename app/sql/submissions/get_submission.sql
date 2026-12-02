-- feature: submissions
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: One submission in full, with submitter, reviewer and linked places, for its detail page.
--
-- Parameters
--   :submission_id   the submission to show
--
-- Result: one row, or no row when the submission does not exist
--   submission_id, submitted_by, submitter_username, kind, title, body,
--   file_path, source_date_earliest, source_date_latest, status, submitted_at,
--   reviewed_by, reviewer_username, reviewed_at, review_note,
--   places   json array of {place_id, name, review_status}, ordered by name;
--            '[]' when the submission has no links
--
-- Returned in any status. Who may see a pending or rejected submission (its
-- author and curators) is decided by the caller from status and submitted_by.
--
-- reviewer is a LEFT JOIN because a pending submission has no reviewer.
-- places is built exactly as in submissions/list_my_submissions: a correlated
-- subquery aggregating the links into one json array, with names taken from
-- the place_current view.
SELECT s.submission_id,
       s.submitted_by,
       submitter.username AS submitter_username,
       s.kind,
       s.title,
       s.body,
       s.file_path,
       s.source_date_earliest,
       s.source_date_latest,
       s.status,
       s.submitted_at,
       s.reviewed_by,
       reviewer.username  AS reviewer_username,
       s.reviewed_at,
       s.review_note,
       (SELECT coalesce(json_agg(json_build_object('place_id', pc.place_id,
                                                   'name', pc.name,
                                                   'review_status', pc.review_status)
                                 ORDER BY pc.name, pc.place_id),
                        '[]'::json)
        FROM submission_place sp
        JOIN place_current pc ON pc.place_id = sp.place_id
        WHERE sp.submission_id = s.submission_id) AS places
FROM submission s
JOIN app_user submitter     ON submitter.user_id = s.submitted_by
LEFT JOIN app_user reviewer ON reviewer.user_id = s.reviewed_by
WHERE s.submission_id = :submission_id;
