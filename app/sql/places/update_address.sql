-- feature: places
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Changes one address history row of a place: neighbourhood, coordinates, street address and period.
--
-- Parameters
--   :place_address_id  the row to change
--   :place_id          the place the row must belong to
--   :neighbourhood_id, :latitude, :longitude, :address_text
--                      the new values, as in places/insert_address
--   :is_exact, :valid_start, :valid_end, :start_earliest, :start_latest,
--   :end_earliest, :end_latest, :is_ongoing
--                      the new period, as in places/insert_place
--
-- Result: one row when the row was changed, no row when no row with that id
-- belongs to that place
--   place_address_id
--
-- The row is matched on both ids, so a row of another place is never changed.
-- The same database rules as in places/insert_address apply.
UPDATE place_address
SET neighbourhood_id = :neighbourhood_id::bigint,
    latitude         = :latitude::double precision,
    longitude        = :longitude::double precision,
    address_text     = NULLIF(btrim(:address_text::text), ''),
    valid_period     = CASE WHEN :is_exact THEN daterange(:valid_start::date, :valid_end::date, '[)') END,
    start_earliest   = :start_earliest::date,
    start_latest     = :start_latest::date,
    end_earliest     = :end_earliest::date,
    end_latest       = :end_latest::date,
    is_ongoing       = :is_ongoing
WHERE place_address_id = :place_address_id
  AND place_id = :place_id
RETURNING place_address_id;
