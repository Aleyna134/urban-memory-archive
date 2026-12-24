-- feature: admin
-- category: DQL
-- description: Query plan of the moderation queue, to show the effect of the index submission_status.
--
-- Parameters: none
EXPLAIN (COSTS OFF)
SELECT s.submission_id,
       s.title,
       s.submitted_at
FROM submission s
WHERE s.status = 'pending'
ORDER BY s.submitted_at,
         s.submission_id;
