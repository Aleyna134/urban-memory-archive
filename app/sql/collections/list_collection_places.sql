-- feature: collections
-- category: DQL
-- description: Places in one collection with their current name, type and neighbourhood, the curator's note and lifetime.
--
-- Parameters
--   :collection_id   the collection
--   :public_only     true  = public page: only public places
--                            (status 'active' and review_status 'approved')
--                    false = curator screen: every active place, any review status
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
