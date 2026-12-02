-- feature: place_types
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Adds a new place type; the database validates the code.
--
-- Parameters
--   :code   stable identifier, lowercase letters, digits and underscores,
--           starting with a letter, 2 to 31 characters (e.g. bookshop)
--   :name   display name (e.g. Bookshop)
--
-- Result: one row
--   place_type_id
--
-- is_active defaults to true and detail_table to NULL; the detail table is
-- created later by add_detail_field, never here.
--
-- Rejected by the database, not checked here:
--   a code that does not match '^[a-z][a-z0-9_]{1,30}$'
--     CHECK on place_type.code                  -> CheckViolation
--   a code that already exists
--     UNIQUE on place_type.code                 -> UniqueViolation
-- The code is checked this strictly because the detail table name is derived
-- from it (place_detail_<code>) and used as an identifier in DDL.
INSERT INTO place_type (code, name)
VALUES (:code, :name)
RETURNING place_type_id;
