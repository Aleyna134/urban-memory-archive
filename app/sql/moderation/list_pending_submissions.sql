-- feature: moderation
-- category: DQL
-- description: Pending memories and sources, oldest first, with submitter, age and linked places; optionally of one kind.
--
-- Parameters
--   :kind   'memory', 'oral_account', 'photo', 'document' or
--           'newspaper_clipping'; NULL = every kind
SELECT s.submission_id,
       s.kind,
       s.title,
       s.body,
       s.file_path,
       s.source_date_earliest,
       s.source_date_latest,
       s.submitted_at,
       now() - s.submitted_at AS age,
       submitter.username     AS submitter_username,
       (SELECT coalesce(json_agg(json_build_object('place_id', pc.place_id,
                                                   'name', pc.name,
                                                   'review_status', pc.review_status)
                                 ORDER BY pc.name, pc.place_id),
                        '[]'::json)
        FROM submission_place sp
        JOIN place_current pc ON pc.place_id = sp.place_id
        WHERE sp.submission_id = s.submission_id) AS places
FROM submission s
JOIN app_user submitter ON submitter.user_id = s.submitted_by
WHERE s.status = 'pending'
  AND (:kind::text IS NULL OR s.kind = :kind::text)
ORDER BY s.submitted_at,
         s.submission_id;
