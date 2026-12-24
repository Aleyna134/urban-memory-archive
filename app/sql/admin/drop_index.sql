-- feature: admin
-- category: DDL
-- description: Drops one of the predefined indexes, chosen by its code.
--
-- Parameters
--   :index_code   an index_code from managed_index
--   :actor_id     the admin doing it
SELECT drop_managed_index(:index_code::text, :actor_id::bigint);
