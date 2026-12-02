-- feature: places
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Every address history row of a place, with its neighbourhood, in timeline order.
--
-- Parameters
--   :place_id   the place
--
-- Result: one row per address row
--   place_address_id, neighbourhood_id, district, neighbourhood_name,
--   latitude, longitude, address_text,
--   valid_period, start_earliest, start_latest, end_earliest, end_latest,
--   is_ongoing       the period as stored, for the period form and for
--                    describe_period
--
-- Order as in places/list_names: earliest possible start first (unknown
-- starts last), then the latest possible start, then the row id.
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
