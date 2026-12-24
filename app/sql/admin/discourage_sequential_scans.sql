-- feature: admin
-- category: DQL
-- description: Tell the planner, for the current transaction only, to avoid sequential scans, so a query plan shows whether an index can serve the query.
--
-- Parameters: none
SELECT set_config('enable_seqscan', 'off', true) AS setting;
