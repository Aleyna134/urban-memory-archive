-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Removes one type history row of a place.
--
-- Parameters
--   :place_type_assignment_id  the row to remove
--   :place_id                  the place the row must belong to
--
-- Result: one row when the row was removed, no row otherwise
--   place_type_assignment_id
--
-- The row is matched on both ids, so a row of another place is never removed.
DELETE FROM place_type_assignment
WHERE place_type_assignment_id = :place_type_assignment_id
  AND place_id = :place_id
RETURNING place_type_assignment_id;
