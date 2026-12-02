-- feature: places
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: One place with its lifetime and its current name, type and address, for the edit page.
--
-- Parameters
--   :place_id   the place
--
-- Result: one row, or no row when the id does not exist
--   place_id, status, merged_into_id, review_status, description,
--   created_by, created_at,
--   valid_period, start_earliest, start_latest, end_earliest, end_latest,
--   is_ongoing                       the lifetime, as stored (for the period form)
--   current_name                     NULL when the place has no primary name
--   current_place_type_id, current_type_name
--   current_neighbourhood_id, current_district, current_neighbourhood_name,
--   current_address_text, current_latitude, current_longitude
--
-- Any status and any review status: the route decides what a merged place
-- (redirect to merged_into_id) or a rejected one shows.
--
-- The current values come from the view place_current, which picks for each
-- history table the row that is known to be still in use, else the one with
-- the latest end. They are LEFT JOINed: a place being built may have no type
-- or address yet. The condition on place_id is pushed into the view: EXPLAIN
-- shows an index scan on place_pkey for the constant id, and each LATERAL
-- lookup reading only that place's rows through the place_id index of its
-- history table.
SELECT p.place_id,
       p.status,
       p.merged_into_id,
       p.review_status,
       p.description,
       p.created_by,
       p.created_at,
       p.valid_period,
       p.start_earliest,
       p.start_latest,
       p.end_earliest,
       p.end_latest,
       p.is_ongoing,
       cur.name             AS current_name,
       cur.place_type_id    AS current_place_type_id,
       pt.name              AS current_type_name,
       cur.neighbourhood_id AS current_neighbourhood_id,
       nb.district          AS current_district,
       nb.name              AS current_neighbourhood_name,
       cur.address_text     AS current_address_text,
       cur.latitude         AS current_latitude,
       cur.longitude        AS current_longitude
FROM place AS p
JOIN place_current AS cur ON cur.place_id = p.place_id
LEFT JOIN place_type AS pt ON pt.place_type_id = cur.place_type_id
LEFT JOIN neighbourhood AS nb ON nb.neighbourhood_id = cur.neighbourhood_id
WHERE p.place_id = :place_id;
