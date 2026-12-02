-- feature: moderation
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Pending memories and sources, oldest first, with submitter, age and linked places; optionally of one kind.
--
-- Parameters
--   :kind   'memory', 'oral_account', 'photo', 'document' or
--           'newspaper_clipping'; NULL = every kind
--
-- Result: one row per submission with status = 'pending'
--   submission_id, kind, title, body, file_path,
--   source_date_earliest, source_date_latest   when the memory or source dates
--                                              from; NULL = unknown
--   submitted_at
--   age                  interval, now() minus submitted_at (days and time of
--                        day, e.g. '3 days 04:12:00'); psycopg returns it as a
--                        datetime.timedelta
--   submitter_username
--   places               json array of {place_id, name, review_status}, ordered
--                        by name; '[]' when the submission has no links
--
-- Curator screen: every linked place is listed, whatever its review status.
-- A linked place may be approved, still pending, or rejected (a place can be
-- rejected after a memory was linked to it), so review_status ('approved',
-- 'pending' or 'rejected') is returned for each link. A curator can see that
-- approving the memory would attach it to a place that is not public. Links
-- never point at a merged place: merge_places re-points them and a trigger
-- refuses new ones.
--
-- places is a correlated subquery that aggregates the links of each
-- submission into one json value, so the result keeps one row per submission.
-- An aggregate without GROUP BY always returns one row, NULL when there are no
-- links; coalesce turns that into an empty array. The name is the current
-- primary name from the place_current view (NULL for a place without one).
--
-- The kind filter is written ":kind IS NULL OR s.kind = :kind" so that one
-- statement serves both "all kinds" and "one kind". The ::text cast gives the
-- parameter a type when NULL is passed.
--
-- Oldest first: submitted_at ascending. Rows created in one transaction share
-- submitted_at (now() is the transaction start), so submission_id breaks the
-- tie.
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
