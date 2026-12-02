-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Removes one name history row of a place.
--
-- Parameters
--   :place_name_id   the row to remove
--   :place_id        the place the row must belong to
--
-- Result: one row when the row was removed, no row otherwise
--   place_name_id
--
-- The row is matched on both ids, so a row of another place is never removed.
-- A merged place has no name rows left (merge_places moved them to the
-- target), so there is nothing here to delete on one.
DELETE FROM place_name
WHERE place_name_id = :place_name_id
  AND place_id = :place_id
RETURNING place_name_id;
