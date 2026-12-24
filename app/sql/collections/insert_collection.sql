-- feature: collections
-- category: DML
-- description: Creates an unpublished collection and returns its id; only an active curator or admin may.
--
-- Parameters
--   :title         collection title; must not be blank
--   :description   free text; NULL or blank is stored as NULL
--   :created_by    the curator or admin creating it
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
