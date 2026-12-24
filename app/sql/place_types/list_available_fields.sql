-- feature: place_types
-- category: DQL
-- description: Catalog fields that have not been added to a place type yet, for the "add field" form.
--
-- Parameters
--   :place_type_id   the type the form is for
SELECT c.field_id,
       c.column_name,
       c.data_type,
       c.label
FROM detail_field_catalog c
WHERE NOT EXISTS (SELECT 1
                  FROM place_type_detail_field f
                  WHERE f.place_type_id = :place_type_id
                    AND f.field_id = c.field_id)
ORDER BY c.label, c.field_id;
