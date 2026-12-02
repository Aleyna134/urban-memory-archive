-- feature: collections
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Creates an unpublished collection and returns its id; only an active curator or admin may.
--
-- Parameters
--   :title         collection title; must not be blank
--   :description   free text; NULL or blank is stored as NULL
--   :created_by    the curator or admin creating it
--
-- Result: one row when the collection was created, no row when it was not
--   collection_id
--
-- No row is returned (and nothing is written) when :created_by is not an
-- active curator or admin: a contributor, a deactivated account or an id that
-- does not exist. INSERT ... SELECT ... WHERE EXISTS writes the row only when
-- the SELECT produces one, and it produces one only when the EXISTS test on
-- app_user holds; the same test collections/set_published makes for its actor
-- and the database function assert_role makes for reviews and merges.
--
-- A new collection is unpublished: is_published and published_at keep their
-- defaults (false, NULL), which is the combination the CHECK
-- collection_publish_state_ck allows for an unpublished collection.
-- Publishing is a separate, logged action (collections/set_published).
--
-- Rejected by the database:
--   a blank title                    CHECK on collection.title -> CheckViolation
INSERT INTO collection (title, description, created_by)
SELECT :title,
       nullif(btrim(:description), ''),
       :created_by
WHERE EXISTS (SELECT 1
              FROM app_user AS creator
              WHERE creator.user_id = :created_by
                AND creator.is_active
                AND creator.role IN ('curator', 'admin'))
RETURNING collection_id;
