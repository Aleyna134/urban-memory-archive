-- feature: place_types
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Changes the display name of a place type; its code and detail table stay as they are.
--
-- Parameters
--   :place_type_id   the type to rename
--   :name            the new display name
--
-- Result: one row when the type exists, no row otherwise
--   place_type_id, code, name
--
-- Only the name changes. The code is the stable identifier: the detail table
-- is named place_detail_<code>, and the CHECK place_type_detail_table_ck pins
-- detail_table to exactly that name, so the code of a type that has detail
-- fields cannot change at all.
UPDATE place_type
SET name = :name
WHERE place_type_id = :place_type_id
RETURNING place_type_id,
          code,
          name;
