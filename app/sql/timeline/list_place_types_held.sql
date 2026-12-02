-- feature: timeline
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: The distinct types a place has or has had, current type first, then in the order they were first held.
--
-- Parameters
--   :place_id   the place
--
-- Result: one row per type that appears in the place's type history; no rows
-- when it has none
--   place_type_id, name, code
--   is_current       true for the type the place has now (from place_current)
--
-- The page shows the subtype details of each of these types with
-- place_types/get_place_details: a cinema that became an arcade keeps its
-- screen count.
--
-- A place can hold the same type in several periods (a cinema, then a shop,
-- then a cinema again), so the assignment rows are grouped by type. Within
-- the types that are not current, the order is by the earliest possible start
-- of any of their periods, min(lower(possible_period)); a type held only in
-- periods with an unknown start comes last.
SELECT pt.place_type_id,
       pt.name,
       pt.code,
       coalesce(pt.place_type_id = cur.place_type_id, false) AS is_current
FROM place_type_assignment AS pta
JOIN place_type AS pt ON pt.place_type_id = pta.place_type_id
JOIN place_current AS cur ON cur.place_id = pta.place_id
WHERE pta.place_id = :place_id
GROUP BY pt.place_type_id, pt.name, pt.code, cur.place_type_id
ORDER BY is_current DESC,
         min(lower(pta.possible_period)) NULLS LAST,
         pt.name,
         pt.place_type_id;
