-- feature: submissions
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: One submission in full, with submitter, reviewer and linked places, for its detail page.
--
-- Parameters
--   :submission_id   the submission to show
--   :viewer_id       the logged-in user looking at it; NULL for an anonymous
--                    visitor
--
-- Result: one row, or no row when the submission does not exist
--   submission_id, submitted_by, submitter_username, kind, title, body,
--   file_path, source_date_earliest, source_date_latest, status, submitted_at,
--   reviewed_by, reviewer_username, reviewed_at, review_note,
--   places   json array of {place_id, name, review_status}, ordered by name,
--            holding only the linked places the viewer may see (below);
--            '[]' when there are none
--
-- Returned in any status. Who may see a pending or rejected submission (its
-- author and curators) is decided by the caller from status and submitted_by.
--
-- Which linked places are listed
--   An approved submission is public, but a place it is linked to may still be
--   pending or may have been rejected. Such a place is not public, so it is
--   listed only when one of these holds:
--     the place is approved (review_status = 'approved'),
--     the viewer created the place (place.created_by = :viewer_id),
--     the viewer is an active curator or admin (the same app_user test the
--     database function assert_role makes).
--   For an anonymous viewer :viewer_id is NULL, so the second test is NULL
--   (not true) and the EXISTS finds no user: only approved places remain.
--   The place's status is not tested, so the rule is the same for an active
--   and a merged place; a link normally points at an active place, because
--   merging re-points the links of the merged place to its target.
--   The EXISTS does not depend on the place, so PostgreSQL evaluates it once
--   for all linked places together, not once per linked place: EXPLAIN shows
--   it as an InitPlan (an index scan on app_user_pkey) inside the places
--   subquery.
--
-- reviewer is a LEFT JOIN because a pending submission has no reviewer.
-- places is a correlated subquery, as in submissions/list_my_submissions,
-- aggregating the visible links into one json array, with names taken from
-- the place_current view; place itself is joined for created_by, which the
-- view does not carry.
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
