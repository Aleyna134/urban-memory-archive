-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Changes one type history row of a place: the type and its period.
--
-- Parameters
--   :place_type_assignment_id  the row to change
--   :place_id                  the place the row must belong to
--   :place_type_id             the new type
--   :is_exact, :valid_start, :valid_end, :start_earliest, :start_latest,
--   :end_earliest, :end_latest, :is_ongoing
--                              the new period, as in places/insert_place
--
-- Result: one row when the row was changed, no row when no row with that id
-- belongs to that place
--   place_type_assignment_id
--
-- The row is matched on both ids, so a row of another place is never changed.
-- The same database rules as in places/insert_type apply.
UPDATE place_type_assignment
SET place_type_id  = :place_type_id::bigint,
    valid_period   = CASE WHEN :is_exact THEN daterange(:valid_start::date, :valid_end::date, '[)') END,
    start_earliest = :start_earliest::date,
    start_latest   = :start_latest::date,
    end_earliest   = :end_earliest::date,
    end_latest     = :end_latest::date,
    is_ongoing     = :is_ongoing
WHERE place_type_assignment_id = :place_type_assignment_id
  AND place_id = :place_id
RETURNING place_type_assignment_id;
