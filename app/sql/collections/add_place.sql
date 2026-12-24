-- feature: collections
-- category: DML
-- description: Adds a place to a collection with an optional note; only an active curator or admin may.
--
-- Parameters
--   :collection_id   the collection
--   :place_id        the place to add
--   :note            why the place belongs here; NULL or blank is stored as NULL
--   :added_by        the curator or admin adding it
INSERT INTO collection_place (collection_id, place_id, note, added_by)
SELECT :collection_id,
       :place_id,
       nullif(btrim(:note), ''),
       :added_by
WHERE EXISTS (SELECT 1
              FROM app_user AS adder
              WHERE adder.user_id = :added_by
                AND adder.is_active
                AND adder.role IN ('curator', 'admin'));
