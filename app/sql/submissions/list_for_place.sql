-- feature: submissions
-- category: DQL
-- description: Approved memories and sources linked to one place, ordered by the date they come from.
--
-- Parameters
--   :place_id   the place whose page is shown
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
