-- feature: collections
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Creates an unpublished collection and returns its id.
--
-- Parameters
--   :title         collection title; must not be blank
--   :description   free text; NULL or blank is stored as NULL
--   :created_by    the curator creating it
--
-- Result: one row
--   collection_id
--
-- A new collection is unpublished: is_published and published_at keep their
-- defaults (false, NULL), which is the combination the CHECK
-- collection_publish_state_ck allows for an unpublished collection.
-- Publishing is a separate, logged action (collections/set_published).
--
-- Rejected by the database:
--   a blank title                    CHECK on collection.title -> CheckViolation
--   a creator that does not exist    foreign key -> ForeignKeyViolation
INSERT INTO collection (title, description, created_by)
VALUES (:title, nullif(btrim(:description), ''), :created_by)
RETURNING collection_id;
