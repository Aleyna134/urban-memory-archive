-- feature: admin
-- category: DDL
-- description: Creates the moderation log partition for one year and returns its table name.
--
-- Parameters
--   :year       calendar year, 2000 to 2100 (normally admin/next_partition_year)
--   :actor_id   the admin doing it
SELECT create_moderation_log_partition(:year::int, :actor_id::bigint) AS table_name;
