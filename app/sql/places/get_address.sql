-- feature: places
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: One address history row of a place, for pre-filling its edit form.
--
-- Parameters
--   :place_address_id  the row
--   :place_id          the place the row must belong to
--
-- Result: one row, or no row when no row with that id belongs to that place
--   place_address_id, place_id, neighbourhood_id, district, neighbourhood_name,
--   latitude, longitude, address_text,
--   valid_period, start_earliest, start_latest, end_earliest, end_latest,
--   is_ongoing
SELECT pa.place_address_id,
       pa.place_id,
       pa.neighbourhood_id,
       nb.district,
       nb.name AS neighbourhood_name,
       pa.latitude,
       pa.longitude,
       pa.address_text,
       pa.valid_period,
       pa.start_earliest,
       pa.start_latest,
       pa.end_earliest,
       pa.end_latest,
       pa.is_ongoing
FROM place_address AS pa
JOIN neighbourhood AS nb ON nb.neighbourhood_id = pa.neighbourhood_id
WHERE pa.place_address_id = :place_address_id
  AND pa.place_id = :place_id;
