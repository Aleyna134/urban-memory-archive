-- feature: merge
-- category: DML
-- description: Merge one place into another with the database function merge_places and return the merge's id.
--
-- Parameters
--   :source_id   the place that disappears (becomes status 'merged')
--   :target_id   the place that remains and receives the source's records
--   :actor_id    the curator or admin merging
--   :note        the curator's reason, may be NULL
SELECT merge_places(:source_id::bigint, :target_id::bigint, :actor_id::bigint, :note::text) AS merge_id;
