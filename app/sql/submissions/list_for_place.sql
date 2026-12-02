-- feature: submissions
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Approved memories and sources linked to one place, ordered by the date they come from.
--
-- Parameters
--   :place_id   the place whose page is shown
--
-- Result: one row per approved submission linked to the place
--   submission_id, kind, title, body, file_path,
--   source_date_earliest, source_date_latest   NULL = unknown
--   submitter_username, submitted_at
--
-- Public: only submissions with status = 'approved' are returned. Whether the
-- place itself may be shown (status = 'active' and review_status = 'approved')
-- is checked by the place page before it calls this query.
--
-- Order: by the date the memory or source comes from, earliest first. That is
-- source_date_earliest, or source_date_latest when only the latest is known
-- ("before 1975" sorts at 1975). Submissions with no source date at all come
-- last (NULLS LAST), then by when they were submitted.
--
-- The lookup starts from submission_place, which has an index on place_id
-- (submission_place_place_idx) for exactly this question.
SELECT s.submission_id,
       s.kind,
       s.title,
       s.body,
       s.file_path,
       s.source_date_earliest,
       s.source_date_latest,
       submitter.username AS submitter_username,
       s.submitted_at
FROM submission_place sp
JOIN submission s       ON s.submission_id = sp.submission_id
JOIN app_user submitter ON submitter.user_id = s.submitted_by
WHERE sp.place_id = :place_id
  AND s.status = 'approved'
ORDER BY coalesce(s.source_date_earliest, s.source_date_latest) NULLS LAST,
         s.submitted_at,
         s.submission_id;
