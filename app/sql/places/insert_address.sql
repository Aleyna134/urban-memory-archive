-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Adds an address (neighbourhood, coordinates, optional street address) with its period to a place.
--
-- Parameters
--   :place_id          the place
--   :neighbourhood_id  neighbourhood of the address
--   :latitude          WGS84 degrees, picked on the map or typed
--   :longitude
--   :address_text      street address; a blank value is stored as NULL
--   :created_by        user adding the row
--   :is_exact, :valid_start, :valid_end, :start_earliest, :start_latest,
--   :end_earliest, :end_latest, :is_ongoing
--                      when the place was at this address, as in places/insert_place
--
-- Result: one row
--   place_address_id
--
-- The numeric parameters are cast explicitly because form values arrive as
-- text; a value that is not a number fails the cast with a DataError.
--
-- Rejected by the database, not checked here
--   two addresses of the place certain on the same day:
--     exclusion constraint place_address_no_overlap    -> ExclusionViolation
--   an invalid period: place_address_period_ck         -> CheckViolation
--   coordinates outside -90..90 / -180..180: CHECKs    -> CheckViolation
--   an unknown neighbourhood: foreign key              -> ForeignKeyViolation
--   a merged place: trigger place_address_reject_merged -> CheckViolation
INSERT INTO place_address (place_id,
                           neighbourhood_id,
                           latitude,
                           longitude,
                           address_text,
                           created_by,
                           valid_period,
                           start_earliest,
                           start_latest,
                           end_earliest,
                           end_latest,
                           is_ongoing)
VALUES (:place_id,
        :neighbourhood_id::bigint,
        :latitude::double precision,
        :longitude::double precision,
        NULLIF(btrim(:address_text::text), ''),
        :created_by,
        CASE WHEN :is_exact THEN daterange(:valid_start::date, :valid_end::date, '[)') END,
        :start_earliest::date,
        :start_latest::date,
        :end_earliest::date,
        :end_latest::date,
        :is_ongoing)
RETURNING place_address_id;
