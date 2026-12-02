-- feature: admin
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Every year of the moderation log, attached as a partition or detached as an archive, with its number of rows.
--
-- Parameters: none
--
-- Result: one row per log year, ordered by log_year
--   log_year      calendar year (in Europe/Istanbul) the partition holds
--   table_name    the partition (moderation_log_<year>) or, once detached,
--                 the archive table (moderation_log_archive_<year>)
--   state         'attached'  part of moderation_log, receives new entries
--                 'archived'  detached; readable through admin/read_archive
--   detached_at   when it was detached; NULL while attached
--   row_count     number of log entries in it (0 for an empty partition)
--
-- The list comes from the view moderation_log_partition, which reads the
-- attached partitions from the system catalog pg_inherits and the archives from
-- the table moderation_log_archive.
--
-- Counting attached partitions without naming them
--   Every table has the hidden system column tableoid: the oid of the table a
--   row was physically read from. Read through the parent moderation_log, it
--   tells which partition each row lives in, so one GROUP BY tableoid counts
--   all attached partitions at once, with no table name in the SQL.
--   to_regclass(table_name) turns the partition's name from the view into the
--   same oid for the join. This counts exactly what is stored in each
--   partition, whatever its boundaries are, instead of recomputing the year
--   from logged_at. A partition without rows has no group, so the LEFT JOIN
--   gives NULL and coalesce turns it into 0.
--
-- Counting archived years
--   An archive table is no longer part of moderation_log. Its rows are read
--   through read_moderation_log_archive(year), which looks the table name up in
--   moderation_log_archive. That function raises undefined_table for a year
--   that has no archive, so it must never run for an attached year. The CASE
--   guarantees it: the scalar subquery in the ELSE branch is a correlated
--   subplan, and PostgreSQL executes it only for rows that reach that branch,
--   i.e. archived ones.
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
