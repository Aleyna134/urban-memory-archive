-- feature: places
-- category: DQL
-- description: Places created by one user, newest first, with their current name and review state.
--
-- Parameters
--   :user_id   the creator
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
