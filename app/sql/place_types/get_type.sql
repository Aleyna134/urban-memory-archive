-- feature: place_types
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: One place type by id, for the type's admin page.
--
-- Parameters
--   :place_type_id   the type to read
--
-- Result: one row, or no row when the id does not exist
--   place_type_id, code, name, is_active,
--   detail_table   name of the subtype detail table, NULL until the first
--                  detail field is added
SELECT place_type_id,
       code,
       name,
       is_active,
       detail_table
FROM place_type
WHERE place_type_id = :place_type_id;
