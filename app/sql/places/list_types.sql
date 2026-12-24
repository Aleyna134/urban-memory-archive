-- feature: places
-- category: DQL
-- description: Every type history row of a place, with the type's code and name, in timeline order.
--
-- Parameters
--   :place_id   the place
SELECT pta.place_type_assignment_id,
       pta.place_type_id,
       pt.code      AS type_code,
       pt.name      AS type_name,
       pt.is_active AS type_is_active,
       pta.valid_period,
       pta.start_earliest,
       pta.start_latest,
       pta.end_earliest,
       pta.end_latest,
       pta.is_ongoing
FROM place_type_assignment AS pta
JOIN place_type AS pt ON pt.place_type_id = pta.place_type_id
WHERE pta.place_id = :place_id
ORDER BY lower(pta.possible_period) NULLS LAST,
         pta.start_latest NULLS LAST,
         pta.place_type_assignment_id;
