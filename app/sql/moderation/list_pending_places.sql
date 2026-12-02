-- feature: moderation
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Active places waiting for review, oldest first, with current name, type, neighbourhood, creator, age and lifetime.
--
-- Parameters: none
--
-- Result: one row per place with status = 'active' and review_status = 'pending'
--   place_id
--   name                 current primary name (from place_current); NULL if none
--   place_type           name of the current type; NULL if none
--   district, neighbourhood   of the current address; NULL if none
--   description, created_at
--   age                  interval, now() minus created_at (days and time of
--                        day); psycopg returns it as a datetime.timedelta
--   creator_username     NULL when the place has no recorded creator
--   valid_period, start_earliest, start_latest, end_earliest, end_latest, is_ongoing
--                        the place's lifetime as stored: either an exact period
--                        or uncertain bounds, never both
--
-- Curator screen: status = 'active', review_status = 'pending'. The status
-- test matters. A pending place that was merged into another place keeps
-- review_status = 'pending' for good (a merged row is frozen and can no
-- longer be reviewed), so without it the queue would show places that no
-- longer exist on their own.
--
-- place_current is a plain view; PostgreSQL merges it into this query, so its
-- name, address and type lookups run only for the pending places. EXPLAIN on
-- the seeded data shows the view's place rows joined to the filtered pending
-- places first, then one "Limit over Sort" lookup per remaining row. The type
-- and neighbourhood are LEFT JOINs because a place may have been entered
-- without them.
--
-- Oldest first: created_at ascending, place_id breaks the tie between places
-- created in one transaction (they share now()).
SELECT p.place_id,
       pc.name,
       pt.name                AS place_type,
       nb.district,
       nb.name                AS neighbourhood,
       p.description,
       p.created_at,
       now() - p.created_at   AS age,
       creator.username       AS creator_username,
       p.valid_period,
       p.start_earliest,
       p.start_latest,
       p.end_earliest,
       p.end_latest,
       p.is_ongoing
FROM place p
JOIN place_current pc      ON pc.place_id = p.place_id
LEFT JOIN place_type pt    ON pt.place_type_id = pc.place_type_id
LEFT JOIN neighbourhood nb ON nb.neighbourhood_id = pc.neighbourhood_id
LEFT JOIN app_user creator ON creator.user_id = p.created_by
WHERE p.status = 'active'
  AND p.review_status = 'pending'
ORDER BY p.created_at,
         p.place_id;
