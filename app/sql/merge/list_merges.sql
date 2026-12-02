-- feature: merge
-- owner: Both
-- category: DQL
-- author: agent
-- description: Merge history, newest first: who merged which place into which, when, and why.
--
-- Parameters
--   :limit   maximum number of rows; NULL = all
--
-- Result: one row per merge
--   merge_id, merged_at
--   merged_by, merged_by_username
--   source_place_id
--   source_name             the source's name at the time of the merge, read
--                           from the snapshot (the source has no names of its
--                           own any more)
--   target_place_id
--   target_name             the target's current primary name (place_current);
--                           NULL when the target was itself merged later and
--                           its names moved on
--   target_merged_into_id   the place the target was merged into later, or
--                           NULL; the route links there when it is set
--   note                    the curator's note, may be NULL
--
-- The name at the time of the merge
--   place_merge.source_snapshot is a jsonb object written by merge_places
--   before it changed anything. Its key 'names' is an array with one object
--   per place_name row of the source, made by to_jsonb(row), so the keys are
--   the column names. jsonb_to_recordset turns that array back into rows with
--   the listed columns and types (possible_period is stored as its text form,
--   e.g. '[1970-01-01,1985-01-01)', and is read back as a daterange). The
--   LATERAL subquery reads the snapshot of the merge row it is joined to and
--   picks one name with the rule of the view place_current: primary names
--   first, then a name known to be still in use, then no known end, then the
--   latest end and the latest start, then the row entered last. LEFT JOIN
--   keeps a merge whose source had no names (source_name is then NULL).
SELECT pm.merge_id,
       pm.merged_at,
       pm.merged_by,
       u.username          AS merged_by_username,
       pm.source_place_id,
       snap.name           AS source_name,
       pm.target_place_id,
       tc.name             AS target_name,
       t.merged_into_id    AS target_merged_into_id,
       pm.note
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
ORDER BY pm.merged_at DESC,
         pm.merge_id DESC
LIMIT :limit;
