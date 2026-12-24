-- feature: collections
-- category: DML
-- description: Changes the title and description of a collection.
--
-- Parameters
--   :collection_id   the collection
--   :title           new title; must not be blank
--   :description     new description; NULL or blank is stored as NULL
UPDATE collection
SET title       = :title,
    description = nullif(btrim(:description), '')
WHERE collection_id = :collection_id;
