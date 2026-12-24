-- feature: timeline
-- category: DQL
-- description: The distinct types a place has or has had, current type first, then in the order they were first held.
--
-- Parameters
--   :place_id   the place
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
