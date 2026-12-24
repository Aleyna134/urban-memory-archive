-- feature: admin
-- category: DQL
-- description: The admin-managed indexes, whether each exists right now, and its size on disk.
--
-- Parameters: none
SELECT s.index_code,
       s.index_name,
       s.table_name,
       s.description,
       s.is_created,
       pg_relation_size(to_regclass(s.index_name::text))                 AS index_size_bytes,
       pg_size_pretty(pg_relation_size(to_regclass(s.index_name::text))) AS index_size
FROM managed_index_status s
ORDER BY s.table_name,
         s.index_code;
