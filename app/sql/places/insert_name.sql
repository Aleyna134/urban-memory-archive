-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Adds a name (primary or alias) with the period it was in use to a place's name history.
--
-- Parameters
--   :place_id        the place
--   :name            the name; surrounding spaces are removed
--   :is_primary      true = the place's name in that period, false = an alias
--   :created_by      user adding the row
--   :is_exact, :valid_start, :valid_end, :start_earliest, :start_latest,
--   :end_earliest, :end_latest, :is_ongoing
--                    when the name was in use, as in places/insert_place
--
-- Result: one row
--   place_name_id
--
-- Rejected by the database, not checked here
--   a primary name certain on a day another primary name of the place is also
--   certain on: exclusion constraint place_name_no_overlap  -> ExclusionViolation
--     The constraint compares certain_period, so two exact primary names may
--     not overlap, while an alias (is_primary = false, outside the
--     constraint's WHERE) or an uncertain row that only possibly overlaps is
--     accepted.
--   an invalid period: place_name_period_ck                   -> CheckViolation
--   a blank name: CHECK on name                               -> CheckViolation
--   a merged place: trigger place_name_reject_merged          -> CheckViolation
INSERT INTO place_name (place_id,
                        name,
                        is_primary,
                        created_by,
                        valid_period,
                        start_earliest,
                        start_latest,
                        end_earliest,
                        end_latest,
                        is_ongoing)
VALUES (:place_id,
        btrim(:name::text),
        :is_primary,
        :created_by,
        CASE WHEN :is_exact THEN daterange(:valid_start::date, :valid_end::date, '[)') END,
        :start_earliest::date,
        :start_latest::date,
        :end_earliest::date,
        :end_latest::date,
        :is_ongoing)
RETURNING place_name_id;
