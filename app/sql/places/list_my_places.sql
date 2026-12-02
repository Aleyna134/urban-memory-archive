-- feature: places
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Places created by one user, newest first, with their current name and review state.
--
-- Parameters
--   :user_id   the creator
--
-- Result: one row per place the user created, in any status
--   place_id, current_name, status, review_status, created_at,
--   merged_into_id, merged_into_name
--
-- This lets a contributor find their own pending places (which are not public
-- and do not appear in search) and see which were approved or rejected.
--
-- A merged place has no history rows left (merge_places moved them to the
-- target), so its current_name is NULL; merged_into_name is the target's
-- current name, so the list can still say what became of it.
--
-- Places created in one transaction share created_at (now() is the
-- transaction start), so place_id breaks the tie: a higher id is newer.
SELECT p.place_id,
       cur.name          AS current_name,
       p.status,
       p.review_status,
       p.created_at,
       p.merged_into_id,
       target.name       AS merged_into_name
FROM place AS p
JOIN place_current AS cur ON cur.place_id = p.place_id
LEFT JOIN place_current AS target ON target.place_id = p.merged_into_id
WHERE p.created_by = :user_id
ORDER BY p.created_at DESC,
         p.place_id DESC;
