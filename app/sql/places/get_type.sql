-- feature: places
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: One type history row of a place, for pre-filling its edit form.
--
-- Parameters
--   :place_type_assignment_id  the row
--   :place_id                  the place the row must belong to
--
-- Result: one row, or no row when no row with that id belongs to that place
--   place_type_assignment_id, place_id, place_type_id, type_code, type_name,
--   type_is_active,
--   valid_period, start_earliest, start_latest, end_earliest, end_latest,
--   is_ongoing
--
-- type_is_active is returned because a row may hold a type that has since
-- been deactivated; the edit form's select box (core/list_place_types without
-- inactive types) would not otherwise contain it.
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
