-- feature: place_types
-- category: DQL
-- description: The detail fields of a type with a place's current value for each, one row per form input.
--
-- Parameters
--   :place_id        the place being edited or shown
--   :place_type_id   the type whose fields are wanted (usually the place's
--                    current type)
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
