-- feature: timeline
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: One place with its current name, type and address, its lifetime and its merge target, for the timeline page header.
--
-- Parameters
--   :place_id   the place; any status and any review status (the route
--               decides what may be shown)
--
-- Result: one row, or no row when the id does not exist
--   place_id, status, review_status, description,
--   created_by, created_by_username, created_at
--   current_name                     most recent primary name
--   current_place_type_id, current_type_name
--   current_address_text, current_neighbourhood_id,
--   current_neighbourhood_name, current_district,
--   current_latitude, current_longitude
--   valid_period, start_earliest, start_latest, end_earliest, end_latest,
--   is_ongoing                       the lifetime as stored
--   merged_into_id                   the place this one was merged into, NULL
--                                    while active
--   merged_into_name                 that place's current name
--
-- The current values come from the view place_current (for each history table
-- the row known to be still in use, else the one with the latest end). They
-- are LEFT JOINed lookups: a place may have no type or address yet, and a
-- merged place has none at all, because its history rows were moved to its
-- target; for a merged place every current_ column is NULL. The name it had
-- when it was merged is kept in the merge record (list_merged_sources).
--
-- The target's name is read from a second use of place_current, joined on
-- merged_into_id. Chains of merges are kept one level deep by merge_places, so
-- the target is always an active place and one join is enough.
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
