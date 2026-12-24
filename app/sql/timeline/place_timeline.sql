-- feature: timeline
-- category: DQL
-- description: Every name, address and type row of a place plus its lifetime, as one ordered event list.
--
-- Parameters
--   :place_id   the place; any status and any review status (the route
--               decides what may be shown)
WITH event AS (
    SELECT 'lifetime'::text              AS kind,
           NULL::bigint                  AS row_id,
           'Lifetime of the place'::text AS label,
           NULL::text                    AS detail,
           NULL::double precision        AS latitude,
           NULL::double precision        AS longitude,
           p.valid_period,
           p.start_earliest,
           p.start_latest,
           p.end_earliest,
           p.end_latest,
           p.is_ongoing,
           p.possible_period
    FROM place AS p
    WHERE p.place_id = :place_id

    UNION ALL

    SELECT 'name',
           pn.place_name_id,
           pn.name,
           CASE WHEN NOT pn.is_primary THEN 'alias' END,
           NULL,
           NULL,
           pn.valid_period,
           pn.start_earliest,
           pn.start_latest,
           pn.end_earliest,
           pn.end_latest,
           pn.is_ongoing,
           pn.possible_period
    FROM place_name AS pn
    WHERE pn.place_id = :place_id

    UNION ALL

    SELECT 'address',
           pa.place_address_id,
           concat_ws(', ', pa.address_text, nb.name, nb.district),
           NULL,
           pa.latitude,
           pa.longitude,
           pa.valid_period,
           pa.start_earliest,
           pa.start_latest,
           pa.end_earliest,
           pa.end_latest,
           pa.is_ongoing,
           pa.possible_period
    FROM place_address AS pa
    JOIN neighbourhood AS nb ON nb.neighbourhood_id = pa.neighbourhood_id
    WHERE pa.place_id = :place_id

    UNION ALL

    SELECT 'type',
           pta.place_type_assignment_id,
           pt.name,
           NULL,
           NULL,
           NULL,
           pta.valid_period,
           pta.start_earliest,
           pta.start_latest,
           pta.end_earliest,
           pta.end_latest,
           pta.is_ongoing,
           pta.possible_period
    FROM place_type_assignment AS pta
    JOIN place_type AS pt ON pt.place_type_id = pta.place_type_id
    WHERE pta.place_id = :place_id
)
SELECT e.kind,
       e.row_id,
       e.label,
       e.detail,
       e.latitude,
       e.longitude,
       e.valid_period IS NOT NULL AS is_exact,
       lower(e.possible_period)   AS period_start,
       upper(e.possible_period)   AS period_end,
       e.valid_period,
       e.start_earliest,
       e.start_latest,
       e.end_earliest,
       e.end_latest,
       e.is_ongoing
FROM event AS e
ORDER BY lower(e.possible_period) NULLS LAST,
         coalesce(lower(e.valid_period), e.start_latest) NULLS LAST,
         CASE e.kind WHEN 'lifetime' THEN 1
                     WHEN 'name'     THEN 2
                     WHEN 'address'  THEN 3
                     ELSE 4
         END,
         e.row_id;
