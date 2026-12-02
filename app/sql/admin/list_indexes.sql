-- feature: admin
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: The admin-managed indexes, whether each exists right now, and its size on disk.
--
-- Parameters: none
--
-- Result: one row per index in the managed_index catalog
--   index_code         the code the page passes to admin/create_index and
--                      admin/drop_index, and that picks the demonstration query
--                      admin/explain_<index_code>
--   index_name         name of the index in the database
--   table_name         the table it is built on
--   description        what it is for
--   is_created         true when the index exists right now
--   index_size_bytes   its size in bytes; NULL when it does not exist
--   index_size         the same, human readable ('16 kB'); NULL when it does
--                      not exist
-- Order: table_name, then index_code.
--
-- managed_index_status is the catalog table managed_index joined with the
-- system view pg_indexes, so is_created always says whether the index really
-- exists, and it already carries table_name and description from
-- managed_index; no second join is needed.
-- to_regclass(name) returns the index's oid, or NULL when no relation of that
-- name exists. pg_relation_size is strict, so it returns NULL for NULL, and so
-- does pg_size_pretty: an index that is not created has no size instead of an
-- error.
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
