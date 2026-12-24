-- feature: place_types
-- category: DML
-- description: Changes the display name of a place type; its code and detail table stay as they are.
--
-- Parameters
--   :place_type_id   the type to rename
--   :name            the new display name
UPDATE place_type
SET name = :name
WHERE place_type_id = :place_type_id
RETURNING place_type_id,
          code,
          name;
