-- feature: merge
-- owner: Both
-- category: DQL
-- author: agent
-- description: One merge for its detail page: who, when, source and target, note, and the source's complete pre-merge snapshot.
--
-- Parameters
--   :merge_id   the merge
--
-- Result: one row, or no row when the id does not exist
--   merge_id, merged_at, merged_by, merged_by_username,
--   source_place_id, source_name, target_place_id, target_name,
--   target_merged_into_id, note
--                     as in merge/list_merges
--   source_snapshot   jsonb (a dict in Python) written by merge_places before
--                     it changed anything, with the keys
--                       place           the source's place row
--                       names, addresses, types
--                                       arrays of its history rows
--                       submission_ids  ids of its linked submissions
--                       collections     its collection_place rows
--                       dismissals      its duplicate_dismissal rows
--                       details         subtype detail values, keyed by
--                                       detail table name
--                     Row by row, what became of the names, addresses and
--                     types is listed by merge/list_merge_outcome.
--
-- source_name is picked from the snapshot's names with the place_current
-- rule; see merge/list_merges for how jsonb_to_recordset reads them.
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
