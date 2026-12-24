-- feature: submissions
-- category: DQL
-- description: One submission in full, with submitter, reviewer and linked places, for its detail page.
--
-- Parameters
--   :submission_id   the submission to show
--   :viewer_id       the logged-in user looking at it; NULL for an anonymous
--                    visitor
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
        JOIN place p          ON p.place_id = sp.place_id
        WHERE sp.submission_id = s.submission_id
          AND (   pc.review_status = 'approved'
               OR p.created_by = :viewer_id
               OR EXISTS (SELECT 1
                          FROM app_user AS viewer
                          WHERE viewer.user_id = :viewer_id
                            AND viewer.is_active
                            AND viewer.role IN ('curator', 'admin')))) AS places
FROM submission s
JOIN app_user submitter     ON submitter.user_id = s.submitted_by
LEFT JOIN app_user reviewer ON reviewer.user_id = s.reviewed_by
WHERE s.submission_id = :submission_id;
