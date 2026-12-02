-- feature: collections
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Changes the note on one place of a collection.
--
-- Parameters
--   :collection_id   the collection
--   :place_id        the place in it
--   :note            the new note; NULL or blank clears it
--
-- Result: none; the affected row count is 0 when the place is not in the
-- collection
UPDATE collection_place
SET note = nullif(btrim(:note), '')
WHERE collection_id = :collection_id
  AND place_id = :place_id;
