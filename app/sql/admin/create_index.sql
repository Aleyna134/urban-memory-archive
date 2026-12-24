-- feature: admin
-- category: DDL
-- description: Creates one of the predefined indexes, chosen by its code.
--
-- Parameters
--   :index_code   an index_code from managed_index (never an index name or
--                 definition)
--   :actor_id     the admin doing it
SELECT create_managed_index(:index_code::text, :actor_id::bigint);
