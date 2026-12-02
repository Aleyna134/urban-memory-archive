-- feature: place_types
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Every place type, active or not, with how many places currently have it and how many detail fields it has.
--
-- Parameters: none
--
-- Result: one row per place type, ordered by name
--   place_type_id, code, name, is_active,
--   detail_table   name of the subtype detail table, NULL until the first
--                  detail field is added
--   place_count    active places (not merged away, any review status) whose
--                  current type is this one
--   field_count    detail fields defined for the type
--
-- This is an admin screen, so deactivated types are listed too: they are hidden
-- only from the "choose a type" lists (core/list_place_types).
--
-- "Current type" is the one place_current picks from the type history. A
-- cinema that became an arcade counts under arcade only.
--
-- Both counts are computed once in a CTE, grouped by type, and LEFT JOINed, so
-- a type with no places or no fields gets 0 instead of disappearing. A
-- correlated subquery per type would evaluate place_current once for every
-- type instead of once in total.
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
