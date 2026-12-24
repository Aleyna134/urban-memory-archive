-- feature: places
-- category: DQL
-- description: Every name history row of a place (primary names and aliases) in timeline order.
--
-- Parameters
--   :place_id   the place
SELECT place_name_id,
       name,
       is_primary,
       valid_period,
       start_earliest,
       start_latest,
       end_earliest,
       end_latest,
       is_ongoing
FROM place_name
WHERE place_id = :place_id
ORDER BY lower(possible_period) NULLS LAST,
         start_latest NULLS LAST,
         place_name_id;
