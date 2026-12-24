-- feature: places
-- category: DML
-- description: Removes one type history row of a place.
--
-- Parameters
--   :place_type_assignment_id  the row to remove
--   :place_id                  the place the row must belong to
DELETE FROM place_type_assignment
WHERE place_type_assignment_id = :place_type_assignment_id
  AND place_id = :place_id
RETURNING place_type_assignment_id;
