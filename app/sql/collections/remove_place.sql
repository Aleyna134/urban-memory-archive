-- feature: collections
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Removes a place from a collection; the place itself is not changed.
--
-- Parameters
--   :collection_id   the collection
--   :place_id        the place to remove from it
--
-- Result: none; the affected row count is 1 when the place was removed and 0
-- when it was not in the collection
DELETE FROM collection_place
WHERE collection_id = :collection_id
  AND place_id = :place_id;
