-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Changes one name history row of a place: the name, primary or alias, and its period.
--
-- Parameters
--   :place_name_id   the row to change
--   :place_id        the place the row must belong to
--   :name            the name; surrounding spaces are removed
--   :is_primary      true = primary name, false = alias
--   :is_exact, :valid_start, :valid_end, :start_earliest, :start_latest,
--   :end_earliest, :end_latest, :is_ongoing
--                    the new period, as in places/insert_place
--
-- Result: one row when the row was changed, no row when no row with that id
-- belongs to that place
--   place_name_id
--
-- The row is matched on both ids. A form that posts the id of another place's
-- row (by mistake or on purpose) changes nothing.
--
-- All six temporal columns are written, so switching modes clears the old
-- ones. The same database rules as in places/insert_name apply: overlapping
-- certain primary names -> ExclusionViolation; invalid period, blank name or a
-- merged place -> CheckViolation.
UPDATE place_name
SET name           = btrim(:name::text),
    is_primary     = :is_primary,
    valid_period   = CASE WHEN :is_exact THEN daterange(:valid_start::date, :valid_end::date, '[)') END,
    start_earliest = :start_earliest::date,
    start_latest   = :start_latest::date,
    end_earliest   = :end_earliest::date,
    end_latest     = :end_latest::date,
    is_ongoing     = :is_ongoing
WHERE place_name_id = :place_name_id
  AND place_id = :place_id
RETURNING place_name_id;
