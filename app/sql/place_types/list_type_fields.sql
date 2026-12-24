-- feature: place_types
-- category: DQL
-- description: Detail fields already added to a place type, with who added them and when.
--
-- Parameters
--   :place_type_id   the type whose fields are listed
SELECT c.field_id,
       c.column_name,
       c.data_type,
       c.label,
       f.added_at,
       u.username AS added_by_username
FROM place_type_detail_field f
JOIN detail_field_catalog c ON c.field_id = f.field_id
LEFT JOIN app_user u        ON u.user_id = f.added_by
WHERE f.place_type_id = :place_type_id
ORDER BY c.label, c.field_id;
