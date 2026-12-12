-- feature: collections
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Places in one collection with their current name, type and neighbourhood, the curator's note and lifetime.
--
-- Parameters
--   :collection_id   the collection
--   :public_only     true  = public page: only public places
--                            (status 'active' and review_status 'approved')
--                    false = curator screen: every active place, any review status
--
-- Result: one row per place in the collection
--   place_id
--   name                  current primary name (from place_current)
--   place_type_id, place_type                    current type
--   place_type_code       the current type's code (NULL if no type is recorded),
--                         which the page uses to pick the type's drawing
--   neighbourhood_id, district, neighbourhood    current address
--   review_status         'pending', 'approved' or 'rejected'
--   note                  the curator's note on this place in this collection
--   added_at
--   added_by_username     who added the place (NULL if that is not recorded)
--   valid_period, start_earliest, start_latest, end_earliest, end_latest, is_ongoing
--                         the place's lifetime as stored (exact period or
--                         uncertain bounds), for display with the period formatter
-- Order: current name, then place_id (a place without a name comes last).
--
-- How it is written
--   The current name, type and neighbourhood come from the view place_current,
--   which picks the most recent row of each history table. Type and
--   neighbourhood are LEFT JOINs because a place may have no type or address
--   recorded yet. EXPLAIN on the seed data shows the planner starting from the
--   collection's rows (Index Cond collection_id on collection_place_pkey) and
--   running the place_current lookups once per place found there, not for
--   every place in the archive. A merged place cannot be in a collection (merge_places moves
--   its collection rows to the target), so status = 'active' holds for every
--   row; it is written out because it is part of the rule for both screens.
SELECT p.place_id,
       pc.name,
       pc.place_type_id,
       pt.name AS place_type,
       pt.code AS place_type_code,
       pc.neighbourhood_id,
       nb.district,
       nb.name AS neighbourhood,
       p.review_status,
       cp.note,
       cp.added_at,
       u.username AS added_by_username,
       p.valid_period,
       p.start_earliest,
       p.start_latest,
       p.end_earliest,
       p.end_latest,
       p.is_ongoing
FROM collection_place AS cp
JOIN place AS p                 ON p.place_id = cp.place_id
JOIN place_current AS pc        ON pc.place_id = p.place_id
LEFT JOIN place_type AS pt      ON pt.place_type_id = pc.place_type_id
LEFT JOIN neighbourhood AS nb   ON nb.neighbourhood_id = pc.neighbourhood_id
LEFT JOIN app_user AS u         ON u.user_id = cp.added_by
WHERE cp.collection_id = :collection_id
  AND p.status = 'active'
  AND (NOT :public_only::boolean OR p.review_status = 'approved')
ORDER BY pc.name NULLS LAST,
         p.place_id;
