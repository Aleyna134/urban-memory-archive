-- feature: submissions
-- category: DQL
-- description: One user's own submissions, newest first, with review outcome and linked places.
--
-- Parameters
--   :user_id   the logged-in user
SELECT s.submission_id,
       s.kind,
       s.title,
       s.status,
       s.submitted_at,
       s.reviewed_at,
       s.review_note,
       reviewer.username AS reviewer_username,
       s.file_path,
       (SELECT coalesce(json_agg(json_build_object('place_id', pc.place_id,
                                                   'name', pc.name,
                                                   'review_status', pc.review_status)
                                 ORDER BY pc.name, pc.place_id),
                        '[]'::json)
        FROM submission_place sp
        JOIN place_current pc ON pc.place_id = sp.place_id
        WHERE sp.submission_id = s.submission_id) AS places
FROM submission s
LEFT JOIN app_user reviewer ON reviewer.user_id = s.reviewed_by
WHERE s.submitted_by = :user_id
ORDER BY s.submitted_at DESC,
         s.submission_id DESC;
