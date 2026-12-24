-- feature: timeline
-- category: DQL
-- description: The place a URL should show, the place itself or the place it was merged into.
--
-- Parameters
--   :place_id   the id from the URL
SELECT p.place_id,
       CASE WHEN p.status = 'merged' THEN p.merged_into_id
            ELSE p.place_id
       END                   AS resolved_place_id,
       p.status = 'merged'   AS was_merged
FROM place AS p
WHERE p.place_id = :place_id;
