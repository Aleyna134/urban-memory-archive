-- feature: admin
-- category: DQL
-- description: Every year of the moderation log, attached as a partition or detached as an archive, with its number of rows.
--
-- Parameters: none
WITH attached_count AS (
    SELECT ml.tableoid AS partition_oid,
           count(*)    AS row_count
    FROM moderation_log ml
    GROUP BY ml.tableoid
)
SELECT mp.log_year,
       mp.table_name,
       mp.state,
       mp.detached_at,
       CASE WHEN mp.state = 'attached'
            THEN coalesce(ac.row_count, 0)
            ELSE (SELECT count(*) FROM read_moderation_log_archive(mp.log_year))
       END AS row_count
FROM moderation_log_partition mp
LEFT JOIN attached_count ac
       ON mp.state = 'attached'
      AND ac.partition_oid = to_regclass(mp.table_name::text)
ORDER BY mp.log_year;
