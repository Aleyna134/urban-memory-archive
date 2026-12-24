-- feature: map
-- category: DQL
-- description: Public places confirmed or possibly active in a year, with the name, address and type they had then.
--
-- Parameters
--   :year            calendar year shown on the map
--   :place_type_id   only places that had this type in :year; NULL = all types
WITH map_year AS (
    SELECT daterange(make_date(:year::int, 1, 1), make_date(:year::int + 1, 1, 1)) AS span
),
place_in_year AS (
    SELECT p.place_id,
           CASE WHEN p.certain_period && y.span THEN 'confirmed'
                ELSE 'possible'
           END                                       AS certainty,
           coalesce(yn.name, pc.name)                AS name,
           coalesce(yt.place_type_id, pc.place_type_id) AS place_type_id,
           yt.place_type_id                          AS year_type_id,
           CASE WHEN ya.place_address_id IS NOT NULL THEN ya.address_text
                ELSE pc.address_text END             AS address_text,
           CASE WHEN ya.place_address_id IS NOT NULL THEN ya.neighbourhood_id
                ELSE pc.neighbourhood_id END         AS neighbourhood_id,
           CASE WHEN ya.place_address_id IS NOT NULL THEN ya.latitude
                ELSE pc.latitude END                 AS latitude,
           CASE WHEN ya.place_address_id IS NOT NULL THEN ya.longitude
                ELSE pc.longitude END                AS longitude
    FROM place p
    CROSS JOIN map_year y
    JOIN place_current pc ON pc.place_id = p.place_id
    LEFT JOIN LATERAL (
        SELECT pn.name
        FROM place_name pn
        WHERE pn.place_id = p.place_id
          AND pn.possible_period && y.span
        ORDER BY pn.is_primary DESC,
                 (pn.certain_period && y.span) DESC,
                 pn.is_ongoing DESC,
                 upper_inf(pn.possible_period) DESC,
                 upper(pn.possible_period) DESC NULLS LAST,
                 lower(pn.possible_period) DESC NULLS LAST,
                 pn.place_name_id DESC
        LIMIT 1
    ) yn ON true
    LEFT JOIN LATERAL (
        SELECT pa.place_address_id, pa.address_text, pa.neighbourhood_id,
               pa.latitude, pa.longitude
        FROM place_address pa
        WHERE pa.place_id = p.place_id
          AND pa.possible_period && y.span
        ORDER BY (pa.certain_period && y.span) DESC,
                 pa.is_ongoing DESC,
                 upper_inf(pa.possible_period) DESC,
                 upper(pa.possible_period) DESC NULLS LAST,
                 lower(pa.possible_period) DESC NULLS LAST,
                 pa.place_address_id DESC
        LIMIT 1
    ) ya ON true
    LEFT JOIN LATERAL (
        SELECT pta.place_type_id
        FROM place_type_assignment pta
        WHERE pta.place_id = p.place_id
          AND pta.possible_period && y.span
        ORDER BY (pta.place_type_id IS NOT DISTINCT FROM :place_type_id::bigint) DESC,
                 (pta.certain_period && y.span) DESC,
                 pta.is_ongoing DESC,
                 upper_inf(pta.possible_period) DESC,
                 upper(pta.possible_period) DESC NULLS LAST,
                 lower(pta.possible_period) DESC NULLS LAST,
                 pta.place_type_assignment_id DESC
        LIMIT 1
    ) yt ON true
    WHERE p.status = 'active'
      AND p.review_status = 'approved'
      AND p.possible_period && y.span
)
SELECT piy.place_id,
       piy.name,
       piy.latitude,
       piy.longitude,
       piy.address_text,
       nb.name        AS neighbourhood,
       nb.district,
       piy.place_type_id,
       pt.name        AS place_type,
       piy.certainty
FROM place_in_year piy
LEFT JOIN neighbourhood nb ON nb.neighbourhood_id = piy.neighbourhood_id
LEFT JOIN place_type pt    ON pt.place_type_id = piy.place_type_id
WHERE piy.latitude IS NOT NULL
  AND (:place_type_id::bigint IS NULL OR piy.year_type_id = :place_type_id::bigint)
ORDER BY piy.place_id;
