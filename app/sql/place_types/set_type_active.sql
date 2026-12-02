-- feature: place_types
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Deactivates or reactivates a place type.
--
-- Parameters
--   :place_type_id   the type to change
--   :is_active       false = deactivate, true = reactivate
--
-- Result: one row when the type exists, no row otherwise
--   place_type_id, code, name, is_active
--
-- A type is never deleted: places that have or had it keep it in their type
-- history, and the reports still count it. Deactivating only hides it from
-- the "choose a type" lists (core/list_place_types filters on is_active), and
-- add_detail_field refuses to add fields to a deactivated type.
UPDATE place_type
SET is_active = :is_active
WHERE place_type_id = :place_type_id
RETURNING place_type_id,
          code,
          name,
          is_active;
