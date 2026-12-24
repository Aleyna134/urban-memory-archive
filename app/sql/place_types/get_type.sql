-- feature: place_types
-- category: DQL
-- description: One place type by id, for the type's admin page.
--
-- Parameters
--   :place_type_id   the type to read
SELECT place_type_id,
       code,
       name,
       is_active,
       detail_table
FROM place_type
WHERE place_type_id = :place_type_id;
