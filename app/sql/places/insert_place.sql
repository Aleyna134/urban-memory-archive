-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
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
--
-- Result: one row
--   place_id
--
-- status and review_status are not listed, so their defaults apply: every new
-- place is 'active' and 'pending' until a curator reviews it. The review
-- trigger on place refuses an insert that is not pending.
--
-- The period arrives as eight form values and is stored in the six temporal
-- columns. valid_period is built only in exact mode; its '[)' bounds make the
-- end date exclusive, and a NULL end gives an open-ended range. Whether the
-- values form a valid period is decided by the CHECK constraint
-- place_lifetime_ck (fuzzy_ok), not here
--   exact with no end but not still open, earliest after latest, ...
--                                      -> CheckViolation
--   a date string that is not a date   -> DataError (from the ::date cast)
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
