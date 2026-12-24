-- feature: place_types
-- category: DDL
-- description: Adds a catalog field to a place type as a real column of its detail table, creating the table on first use.
--
-- Parameters
--   :place_type_id   the type that gets the field
--   :field_id        a field_id from detail_field_catalog (never a column name)
--   :actor_id        the admin doing it
SELECT add_detail_field(:place_type_id, :field_id, :actor_id) AS detail_table;
