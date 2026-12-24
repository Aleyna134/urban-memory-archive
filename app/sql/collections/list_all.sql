-- feature: collections
-- category: DQL
-- description: Every collection, published or not, for the curator screen, with total and public place counts.
--
-- Parameters: none
SELECT c.collection_id,
       c.title,
       c.description,
       c.is_published,
       c.published_at,
       c.created_at,
       u.username AS creator_username,
       count(cp.place_id) AS place_count,
       count(p.place_id) FILTER (WHERE p.status = 'active'
                                   AND p.review_status = 'approved') AS public_place_count
FROM collection AS c
JOIN app_user AS u              ON u.user_id = c.created_by
LEFT JOIN collection_place AS cp ON cp.collection_id = c.collection_id
LEFT JOIN place AS p            ON p.place_id = cp.place_id
GROUP BY c.collection_id, u.username
ORDER BY c.created_at DESC,
         c.collection_id DESC;
