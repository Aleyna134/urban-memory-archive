-- feature: place_types
-- category: DML
-- description: Deactivates or reactivates a place type.
--
-- Parameters
--   :place_type_id   the type to change
--   :is_active       false = deactivate, true = reactivate
UPDATE place_type
SET is_active = :is_active
WHERE place_type_id = :place_type_id
RETURNING place_type_id,
          code,
          name,
          is_active;
