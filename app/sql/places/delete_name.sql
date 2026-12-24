-- feature: places
-- category: DML
-- description: Removes one name history row of a place.
--
-- Parameters
--   :place_name_id   the row to remove
--   :place_id        the place the row must belong to
DELETE FROM place_name
WHERE place_name_id = :place_name_id
  AND place_id = :place_id
RETURNING place_name_id;
