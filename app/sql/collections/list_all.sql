-- feature: collections
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Every collection, published or not, for the curator screen, with total and public place counts.
--
-- Parameters: none
--
-- Result: one row per collection
--   collection_id, title, description, is_published, published_at, created_at
--   creator_username     username of the curator who created the collection
--   place_count          all places in the collection, whatever their review state
--   public_place_count   of those, the public ones (status 'active' and
--                        review_status 'approved'); the rest are not shown on
--                        the public page
-- Order: created_at descending, then collection_id descending.
--
-- How it is written
--   Same shape as collections/list_published without the is_published filter.
--   count(cp.place_id) counts every joined place row; the FILTER clause
--   narrows the second count to public places. A collection without places
--   gets 0 for both because of the LEFT JOINs.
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
