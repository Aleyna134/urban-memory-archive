-- feature: collections
-- category: DML
-- description: Removes a place from a collection; the place itself is not changed.
--
-- Parameters
--   :collection_id   the collection
--   :place_id        the place to remove from it
DELETE FROM collection_place
WHERE collection_id = :collection_id
  AND place_id = :place_id;
