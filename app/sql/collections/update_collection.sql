-- feature: collections
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Changes the title and description of a collection.
--
-- Parameters
--   :collection_id   the collection
--   :title           new title; must not be blank
--   :description     new description; NULL or blank is stored as NULL
--
-- Result: none; the affected row count is 0 when the collection does not exist
--
-- The publication state is not touched here; it changes only through
-- collections/set_published, which also writes the moderation log.
--
-- Rejected by the database:
--   a blank title    CHECK on collection.title -> CheckViolation
UPDATE collection
SET title       = :title,
    description = nullif(btrim(:description), '')
WHERE collection_id = :collection_id;
