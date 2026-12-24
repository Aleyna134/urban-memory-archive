-- feature: collections
-- category: DQL
-- description: Published collections for the public page with the number of public places in each, newest first.
--
-- Parameters: none
SELECT c.collection_id,
       c.title,
       c.description,
       c.published_at,
       u.username AS creator_username,
       count(p.place_id) FILTER (WHERE p.status = 'active'
                                   AND p.review_status = 'approved') AS public_place_count
FROM collection AS c
JOIN app_user AS u              ON u.user_id = c.created_by
LEFT JOIN collection_place AS cp ON cp.collection_id = c.collection_id
LEFT JOIN place AS p            ON p.place_id = cp.place_id
WHERE c.is_published
GROUP BY c.collection_id, u.username
ORDER BY c.published_at DESC,
         c.collection_id DESC;
