-- feature: timeline
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: The place a URL should show, the place itself or the place it was merged into.
--
-- Parameters
--   :place_id   the id from the URL
--
-- Result: one row, or no row when the id does not exist
--   place_id            the id asked for
--   resolved_place_id   the same id for an active place, merged_into_id for a
--                       merged one
--   was_merged          true when the id belongs to a merged place; the route
--                       then redirects to resolved_place_id
--
-- No recursion is needed. When a place is merged, merge_places also re-points
-- every place that had been merged into it to the new target, so
-- merged_into_id always names an active place. The CHECK constraint
-- place_merge_state_ck guarantees that merged_into_id is set exactly when
-- status is 'merged'.
SELECT p.place_id,
       CASE WHEN p.status = 'merged' THEN p.merged_into_id
            ELSE p.place_id
       END                   AS resolved_place_id,
       p.status = 'merged'   AS was_merged
FROM place AS p
WHERE p.place_id = :place_id;
