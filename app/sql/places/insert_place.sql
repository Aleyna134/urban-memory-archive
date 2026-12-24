-- feature: places
-- category: DML
-- description: Creates a place with its lifetime and description; the new place is active and pending review.
--
-- Parameters
--   :created_by      user creating the place
--   :description     free text; a blank value is stored as NULL
--   :is_exact        true = exact period, false = uncertain or unknown
--   :valid_start     exact mode: first day (text 'YYYY-MM-DD')
--   :valid_end       exact mode: day after the last day, NULL when still open
--   :start_earliest  uncertain mode: window for the opening date, NULL = unknown
--   :start_latest
--   :end_earliest    uncertain mode: window for the closing date, NULL = unknown
--   :end_latest
--   :is_ongoing      known to be still open
INSERT INTO place (created_by,
                   description,
                   valid_period,
                   start_earliest,
                   start_latest,
                   end_earliest,
                   end_latest,
                   is_ongoing)
VALUES (:created_by,
        NULLIF(btrim(:description::text), ''),
        CASE WHEN :is_exact THEN daterange(:valid_start::date, :valid_end::date, '[)') END,
        :start_earliest::date,
        :start_latest::date,
        :end_earliest::date,
        :end_latest::date,
        :is_ongoing)
RETURNING place_id;
