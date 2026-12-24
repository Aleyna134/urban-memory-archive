-- feature: place_types
-- category: DQL
-- description: Every place type, active or not, with how many places currently have it and how many detail fields it has.
--
-- Parameters: none
WITH current_counts AS (
    SELECT pc.place_type_id,
           count(*) AS place_count
    FROM place_current pc
    WHERE pc.status = 'active'
    GROUP BY pc.place_type_id
),
field_counts AS (
    SELECT f.place_type_id,
           count(*) AS field_count
    FROM place_type_detail_field f
    GROUP BY f.place_type_id
)
SELECT pt.place_type_id,
       pt.code,
       pt.name,
       pt.is_active,
       pt.detail_table,
       coalesce(cc.place_count, 0) AS place_count,
       coalesce(fc.field_count, 0) AS field_count
FROM place_type pt
LEFT JOIN current_counts cc ON cc.place_type_id = pt.place_type_id
LEFT JOIN field_counts fc   ON fc.place_type_id = pt.place_type_id
ORDER BY pt.name, pt.place_type_id;
