-- feature: collections
-- category: DQL
-- description: One collection in any state, with its creator's username.
--
-- Parameters
--   :collection_id   the collection
SELECT c.collection_id,
       c.title,
       c.description,
       c.is_published,
       c.published_at,
       c.created_at,
       c.created_by,
       u.username AS creator_username
FROM collection AS c
JOIN app_user AS u ON u.user_id = c.created_by
WHERE c.collection_id = :collection_id;
