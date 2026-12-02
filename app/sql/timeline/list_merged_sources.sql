-- feature: timeline
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: The places merged into a place, each with the name it had when it was merged, oldest merge first.
--
-- Parameters
--   :place_id   the place the others were merged into
--
-- Result: one row per merged place; no rows when nothing was merged into it
--   merge_id
--   source_place_id      the merged place (its old URL redirects here)
--   source_name          the merged place's name at the time of its merge
--   merge_target_id      the target recorded in that merge: :place_id for a
--                        direct merge, or a place that was itself merged into
--                        :place_id later
--   merged_at
--   merged_by, merged_by_username
--   note                 the curator's note on the merge, may be NULL
--
-- Which places
--   The rows start from place.merged_into_id rather than from
--   place_merge.target_place_id. If A was merged into B and B later into C,
--   merge_places re-points A to C, but A's merge record still names B. Starting
--   from merged_into_id lists both A and B on C's page, which is every old URL
--   that now leads there.
--
-- The name at the time of the merge
--   place_merge.source_snapshot is a jsonb object written by merge_places
--   before it changed anything. Its key 'names' holds an array with one object
--   per place_name row of the source, each made by to_jsonb(row), so the keys
--   are the column names (name, is_primary, is_ongoing, possible_period,
--   place_name_id, ...). "source_snapshot -> 'names'" returns that array, and
--   jsonb_to_recordset turns it back into rows with the listed columns and
--   types; possible_period is stored in the snapshot as its text form, e.g.
--   '[1970-01-01,1985-01-01)', and is read back as a daterange.
--   From these rows the LATERAL subquery picks one per merge with the same rule
--   as the view place_current: primary names before aliases, then a name known
--   to be still in use, then no known end, then the latest end and the latest
--   start, then the row entered last. LATERAL lets the subquery read the
--   snapshot of the merge row it is joined to. LEFT JOIN keeps a merge whose
--   source had no names (source_name is then NULL).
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
