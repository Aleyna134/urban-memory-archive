-- feature: collections
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: One collection in any state, with its creator's username.
--
-- Parameters
--   :collection_id   the collection
--
-- Result: one row, or none when the collection does not exist
--   collection_id, title, description, is_published, published_at,
--   created_at, created_by, creator_username
--
-- The row is returned whether or not the collection is published; the public
-- page shows it only when is_published is true, the curator screen always.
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
