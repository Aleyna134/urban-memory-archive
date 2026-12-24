-- feature: places
-- category: DQL
-- description: One place with its lifetime and its current name, type and address, for the edit page.
--
-- Parameters
--   :place_id   the place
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
