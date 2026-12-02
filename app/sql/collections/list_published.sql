-- feature: collections
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Published collections for the public page with the number of public places in each, newest first.
--
-- Parameters: none
--
-- Result: one row per published collection
--   collection_id, title, description, published_at
--   creator_username     username of the curator who created the collection
--   public_place_count   places in the collection that are public
--                        (status 'active' and review_status 'approved')
-- Order: published_at descending, then collection_id descending (collections
-- published in the same transaction share published_at).
--
-- How it is written
--   The collection is LEFT JOINed to its places, so a collection with no
--   places still appears, with a count of 0. A pending or rejected place is
--   still a row of the join; count(...) FILTER (WHERE ...) counts only the
--   joined rows whose place is public, so such places are not counted. A
--   merged place never appears here: merge_places re-points collection rows
--   to the target place.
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
