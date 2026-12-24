-- feature: timeline
-- category: DQL
-- description: One place with its current name, type and address, its lifetime and its merge target, for the timeline page header.
--
-- Parameters
--   :place_id   the place; any status and any review status (the route
--               decides what may be shown)
SELECT p.place_id,
       p.status,
       p.review_status,
       p.description,
       p.created_by,
       u.username           AS created_by_username,
       p.created_at,
       cur.name             AS current_name,
       cur.place_type_id    AS current_place_type_id,
       pt.name              AS current_type_name,
       cur.address_text     AS current_address_text,
       cur.neighbourhood_id AS current_neighbourhood_id,
       nb.name              AS current_neighbourhood_name,
       nb.district          AS current_district,
       cur.latitude         AS current_latitude,
       cur.longitude        AS current_longitude,
       p.valid_period,
       p.start_earliest,
       p.start_latest,
       p.end_earliest,
       p.end_latest,
       p.is_ongoing,
       p.merged_into_id,
       target.name          AS merged_into_name
FROM place AS p
JOIN place_current AS cur ON cur.place_id = p.place_id
LEFT JOIN app_user AS u ON u.user_id = p.created_by
LEFT JOIN place_type AS pt ON pt.place_type_id = cur.place_type_id
LEFT JOIN neighbourhood AS nb ON nb.neighbourhood_id = cur.neighbourhood_id
LEFT JOIN place_current AS target ON target.place_id = p.merged_into_id
WHERE p.place_id = :place_id;
