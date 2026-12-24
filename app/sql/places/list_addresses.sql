-- feature: places
-- category: DQL
-- description: Every address history row of a place, with its neighbourhood, in timeline order.
--
-- Parameters
--   :place_id   the place
SELECT pa.place_address_id,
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
WHERE pa.place_id = :place_id
ORDER BY lower(pa.possible_period) NULLS LAST,
         pa.start_latest NULLS LAST,
         pa.place_address_id;
