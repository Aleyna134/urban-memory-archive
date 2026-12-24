-- feature: admin
-- category: DDL
-- description: Detaches a past year from the moderation log and keeps it as a readable archive table.
--
-- Parameters
--   :year       a past calendar year that is currently attached
--   :actor_id   the admin doing it
SELECT detach_moderation_log_partition(:year::int, :actor_id::bigint) AS archive_table;
