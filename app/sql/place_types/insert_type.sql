-- feature: place_types
-- category: DML
-- description: Adds a new place type; the database validates the code.
--
-- Parameters
--   :code   stable identifier, lowercase letters, digits and underscores,
--           starting with a letter, 2 to 31 characters (e.g. bookshop)
--   :name   display name (e.g. Bookshop)
INSERT INTO place_type (code, name)
VALUES (:code, :name)
RETURNING place_type_id;
