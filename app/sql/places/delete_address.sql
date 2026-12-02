-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Removes one address history row of a place.
--
-- Parameters
--   :place_address_id  the row to remove
--   :place_id          the place the row must belong to
--
-- Result: one row when the row was removed, no row otherwise
--   place_address_id
--
-- The row is matched on both ids, so a row of another place is never removed.
DELETE FROM place_address
WHERE place_address_id = :place_address_id
  AND place_id = :place_id
RETURNING place_address_id;
