-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Adds a type (cinema, bookshop, ...) with the period the place had it to a place's type history.
--
-- Parameters
--   :place_id        the place
--   :place_type_id   the type
--   :created_by      user adding the row
--   :is_exact, :valid_start, :valid_end, :start_earliest, :start_latest,
--   :end_earliest, :end_latest, :is_ongoing
--                    when the place had this type, as in places/insert_place
--
-- Result: one row
--   place_type_assignment_id
--
-- Rejected by the database, not checked here
--   two types of the place certain on the same day:
--     exclusion constraint place_type_assignment_no_overlap   -> ExclusionViolation
--   an invalid period: place_type_assignment_period_ck        -> CheckViolation
--   an unknown type: foreign key                              -> ForeignKeyViolation
--   a merged place: trigger place_type_assignment_reject_merged -> CheckViolation
INSERT INTO place_type_assignment (place_id,
                                   place_type_id,
                                   created_by,
                                   valid_period,
                                   start_earliest,
                                   start_latest,
                                   end_earliest,
                                   end_latest,
                                   is_ongoing)
VALUES (:place_id,
        :place_type_id::bigint,
        :created_by,
        CASE WHEN :is_exact THEN daterange(:valid_start::date, :valid_end::date, '[)') END,
        :start_earliest::date,
        :start_latest::date,
        :end_earliest::date,
        :end_latest::date,
        :is_ongoing)
RETURNING place_type_assignment_id;
