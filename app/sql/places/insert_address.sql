-- feature: places
-- category: DML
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
