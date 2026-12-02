-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Replaces the lifetime and description of one place.
--
-- Parameters
--   :place_id        the place to change
--   :description     free text; a blank value is stored as NULL
--   :is_exact, :valid_start, :valid_end, :start_earliest, :start_latest,
--   :end_earliest, :end_latest, :is_ongoing
--                    the new lifetime, as in places/insert_place
--
-- Result: one row when the place exists, no row otherwise
--   place_id
--
-- All six temporal columns are written every time, so switching a lifetime
-- from exact to uncertain (or to unknown) clears the columns of the other mode.
-- The generated columns possible_period and certain_period follow on their own.
--
-- The query does not filter on status. On a merged place the trigger
-- place_merge_state (trg_place_merge_state) rejects any change with a
-- CheckViolation, so the database, not this query, keeps merged places frozen.
-- An invalid period is rejected by place_lifetime_ck (CheckViolation).
-- updated_at is stamped by the trigger place_touch.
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
