-- feature: places
-- category: DML
-- description: Replaces the lifetime and description of one place.
--
-- Parameters
--   :place_id        the place to change
--   :description     free text; a blank value is stored as NULL
--   :is_exact, :valid_start, :valid_end, :start_earliest, :start_latest,
--   :end_earliest, :end_latest, :is_ongoing
--                    the new lifetime, as in places/insert_place
UPDATE place
SET description    = NULLIF(btrim(:description::text), ''),
    valid_period   = CASE WHEN :is_exact THEN daterange(:valid_start::date, :valid_end::date, '[)') END,
    start_earliest = :start_earliest::date,
    start_latest   = :start_latest::date,
    end_earliest   = :end_earliest::date,
    end_latest     = :end_latest::date,
    is_ongoing     = :is_ongoing
WHERE place_id = :place_id
RETURNING place_id;
