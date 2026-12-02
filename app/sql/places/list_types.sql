-- feature: places
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Every type history row of a place, with the type's code and name, in timeline order.
--
-- Parameters
--   :place_id   the place
--
-- Result: one row per type row
--   place_type_assignment_id, place_type_id, type_code, type_name,
--   type_is_active,
--   valid_period, start_earliest, start_latest, end_earliest, end_latest,
--   is_ongoing       the period as stored, for the period form and for
--                    describe_period
--
-- Order as in places/list_names: earliest possible start first (unknown
-- starts last), then the latest possible start, then the row id.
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
