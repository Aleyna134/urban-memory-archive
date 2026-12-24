-- feature: places
-- category: DQL
-- description: One type history row of a place, for pre-filling its edit form.
--
-- Parameters
--   :place_type_assignment_id  the row
--   :place_id                  the place the row must belong to
SELECT pta.place_type_assignment_id,
       pta.place_id,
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
WHERE pta.place_type_assignment_id = :place_type_assignment_id
  AND pta.place_id = :place_id;
