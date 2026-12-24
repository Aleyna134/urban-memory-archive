-- feature: places
-- category: DML
-- description: Removes one address history row of a place.
--
-- Parameters
--   :place_address_id  the row to remove
--   :place_id          the place the row must belong to
DELETE FROM place_address
WHERE place_address_id = :place_address_id
  AND place_id = :place_id
RETURNING place_address_id;
