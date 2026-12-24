-- feature: timeline
-- category: DQL
-- description: The places merged into a place, each with the name it had when it was merged, oldest merge first.
--
-- Parameters
--   :place_id   the place the others were merged into
SELECT pm.merge_id,
       pm.source_place_id,
       snap.name          AS source_name,
       pm.target_place_id AS merge_target_id,
       pm.merged_at,
       pm.merged_by,
       u.username         AS merged_by_username,
       pm.note
FROM place AS src
JOIN place_merge AS pm ON pm.source_place_id = src.place_id
JOIN app_user AS u ON u.user_id = pm.merged_by
LEFT JOIN LATERAL (
    SELECT n.name
    FROM jsonb_to_recordset(pm.source_snapshot -> 'names')
         AS n (place_name_id bigint,
               name text,
               is_primary boolean,
               is_ongoing boolean,
               possible_period daterange)
    ORDER BY n.is_primary DESC,
             n.is_ongoing DESC,
             upper_inf(n.possible_period) DESC,
             upper(n.possible_period) DESC NULLS LAST,
             lower(n.possible_period) DESC NULLS LAST,
             n.place_name_id DESC
    LIMIT 1
) AS snap ON true
WHERE src.merged_into_id = :place_id
ORDER BY pm.merged_at,
         pm.merge_id;
