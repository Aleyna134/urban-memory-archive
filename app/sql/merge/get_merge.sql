-- feature: merge
-- category: DQL
-- description: One merge for its detail page: who, when, source and target, note, and the source's complete pre-merge snapshot.
--
-- Parameters
--   :merge_id   the merge
SELECT pm.merge_id,
       pm.merged_at,
       pm.merged_by,
       u.username          AS merged_by_username,
       pm.source_place_id,
       snap.name           AS source_name,
       pm.target_place_id,
       tc.name             AS target_name,
       t.merged_into_id    AS target_merged_into_id,
       pm.note,
       pm.source_snapshot
FROM place_merge AS pm
JOIN app_user AS u ON u.user_id = pm.merged_by
JOIN place AS t ON t.place_id = pm.target_place_id
JOIN place_current AS tc ON tc.place_id = pm.target_place_id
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
WHERE pm.merge_id = :merge_id;
