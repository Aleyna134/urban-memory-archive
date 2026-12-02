-- feature: place_types
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Catalog fields that have not been added to a place type yet, for the "add field" form.
--
-- Parameters
--   :place_type_id   the type the form is for
--
-- Result: one row per catalog field the type does not have, ordered by label
--   field_id, column_name, data_type, label
--
-- The form posts one of these field_id values to place_types/add_detail_field.
-- Fields can only come from detail_field_catalog, which a migration fills; the
-- application never writes to it, and a column name typed by a user never
-- reaches the database.
--
-- NOT EXISTS is an anti-join: keep a catalog row when no
-- place_type_detail_field row links it to this type.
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
