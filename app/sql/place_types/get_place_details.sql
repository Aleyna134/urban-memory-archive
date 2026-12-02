-- feature: place_types
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: The detail fields of a type with a place's current value for each, one row per form input.
--
-- Parameters
--   :place_id        the place being edited or shown
--   :place_type_id   the type whose fields are wanted (usually the place's
--                    current type)
--
-- Result: one row per field defined for the type, ordered by label; no rows
-- when the type has no fields
--   field_id, column_name, data_type, label   from detail_field_catalog
--   value                                     the place's value as text, NULL
--                                             when it has not been set
--
-- The values live in a table whose name depends on the type, so they cannot
-- be read with a plain join here. get_place_details(place, type) reads that
-- table inside the database and returns the place's row as one jsonb object,
-- e.g. {"screen_count": 3, "has_stage": true}. A function call in FROM is
-- evaluated once, and CROSS JOIN puts that object next to every field row;
-- "details ->> column_name" then picks the field's value as text.
--
-- The text form of a value is what set_place_detail accepts back (3 -> '3',
-- true -> 'true', a date -> '1985-03-01'), so a form can show it and post it
-- unchanged. A field with no value, or a place with no detail row yet, gives
-- NULL because the key is missing from the object.
SELECT c.field_id,
       c.column_name,
       c.data_type,
       c.label,
       d.details ->> c.column_name AS value
FROM place_type_detail_field f
JOIN detail_field_catalog c ON c.field_id = f.field_id
CROSS JOIN get_place_details(:place_id, :place_type_id) AS d (details)
WHERE f.place_type_id = :place_type_id
ORDER BY c.label, c.field_id;
