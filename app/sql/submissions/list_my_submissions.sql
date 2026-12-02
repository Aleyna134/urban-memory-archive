-- feature: submissions
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: One user's own submissions, newest first, with review outcome and linked places.
--
-- Parameters
--   :user_id   the logged-in user
--
-- Result: one row per submission of that user, in any status
--   submission_id, kind, title, status, submitted_at,
--   reviewed_at        NULL while pending
--   review_note        the curator's note, NULL if none or still pending
--   reviewer_username  NULL while pending
--   file_path
--   places             json array of {place_id, name, review_status}, ordered by
--                      name; '[]' when the submission has no links
--
-- places is a correlated subquery: for each submission it aggregates its
-- links into one json value, so the result keeps one row per submission and a
-- template can loop over the array. Aggregating without GROUP BY always yields
-- exactly one row, which is NULL when there is nothing to aggregate; coalesce
-- turns that into an empty array.
--
-- The name is the place's current primary name, read from the place_current
-- view. A link always points at an active place: merging re-points the links
-- of the merged place to the place it was merged into, and a trigger refuses
-- new links to a merged place. name is NULL for a place without a primary name.
-- place_current is a plain view; EXPLAIN shows PostgreSQL merging it into this
-- query, so its name, address and type lookups run only for the linked places,
-- not for every place in the archive.
--
-- Rows created in one transaction share the same submitted_at (now() is the
-- transaction start), so submission_id breaks the tie and keeps the order
-- stable.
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
