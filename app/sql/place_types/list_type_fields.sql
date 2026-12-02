-- feature: place_types
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Detail fields already added to a place type, with who added them and when.
--
-- Parameters
--   :place_type_id   the type whose fields are listed
--
-- Result: one row per field of the type, ordered by label
--   field_id, column_name, data_type, label   from detail_field_catalog
--   added_at                                  when the field was added
--   added_by_username                         the admin who added it
--
-- added_by may be NULL (a field added by a migration or seed script rather than
-- through the admin page), so app_user is LEFT JOINed and the username is then
-- NULL instead of the field being lost.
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
