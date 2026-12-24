-- feature: search
-- category: DQL
-- description: Public places matching optional name, type, neighbourhood and year filters, best name match first.
--
-- Parameters (each filter NULL = no filter)
--   :name              search text, matched against every name the place has had:
--                      primary names, former names and aliases. Pass NULL, not an
--                      empty string, when the search box is empty.
--   :place_type_id     the place has had this type (in :year, when a year is given)
--   :neighbourhood_id  the place has had an address in this neighbourhood
--                      (in :year, when a year is given)
--   :year              calendar year; only places confirmed or possibly active in it
--   :limit             maximum number of rows; NULL = no limit
WITH matching_name AS (
    SELECT pn.place_id,
           pn.place_name_id,
           pn.name,
           pn.is_primary,
           word_similarity(search_key(:name::text), search_key(pn.name)) AS score
    FROM place_name pn
    WHERE :name::text IS NOT NULL
      AND (   search_key(:name::text) <% search_key(pn.name)
           OR search_key(pn.name) LIKE '%'
                  || replace(replace(replace(search_key(:name::text), '\', '\\'), '%', '\%'), '_', '\_')
                  || '%')
),
search_year AS (
    SELECT CASE WHEN :year::int IS NOT NULL
                THEN daterange(make_date(:year::int, 1, 1), make_date(:year::int + 1, 1, 1))
           END AS span
),
matching_place AS (
    SELECT DISTINCT ON (p.place_id)
           p.place_id,
           pc.name,
           CASE WHEN mn.name IS DISTINCT FROM pc.name THEN mn.name END AS matched_name,
           mn.score,
           pc.place_type_id,
           pc.neighbourhood_id,
           CASE WHEN y.span IS NULL                THEN NULL
                WHEN p.certain_period && y.span    THEN 'confirmed'
                ELSE 'possible'
           END AS certainty,
           p.valid_period,
           p.start_earliest,
           p.start_latest,
           p.end_earliest,
           p.end_latest,
           p.is_ongoing
    FROM place p
    CROSS JOIN search_year y
    JOIN place_current pc ON pc.place_id = p.place_id
    LEFT JOIN matching_name mn ON mn.place_id = p.place_id
    WHERE p.status = 'active'
      AND p.review_status = 'approved'
      AND (:name::text IS NULL OR mn.place_id IS NOT NULL)
      AND (y.span IS NULL OR p.possible_period && y.span)
      AND (:place_type_id::bigint IS NULL OR EXISTS (
              SELECT 1
              FROM place_type_assignment pta
              WHERE pta.place_id = p.place_id
                AND pta.place_type_id = :place_type_id::bigint
                AND (y.span IS NULL OR pta.possible_period && y.span)))
      AND (:neighbourhood_id::bigint IS NULL OR EXISTS (
              SELECT 1
              FROM place_address pa
              WHERE pa.place_id = p.place_id
                AND pa.neighbourhood_id = :neighbourhood_id::bigint
                AND (y.span IS NULL OR pa.possible_period && y.span)))
    ORDER BY p.place_id,
             mn.score DESC,
             (mn.name = pc.name) DESC NULLS LAST,
             mn.is_primary DESC,
             mn.place_name_id
)
SELECT mp.place_id,
       mp.name,
       mp.matched_name,
       round(mp.score::numeric, 3) AS similarity,
       mp.place_type_id,
       pt.name                     AS place_type,
       mp.neighbourhood_id,
       nb.district,
       nb.name                     AS neighbourhood,
       mp.certainty,
       mp.valid_period,
       mp.start_earliest,
       mp.start_latest,
       mp.end_earliest,
       mp.end_latest,
       mp.is_ongoing
FROM matching_place mp
LEFT JOIN place_type pt    ON pt.place_type_id = mp.place_type_id
LEFT JOIN neighbourhood nb ON nb.neighbourhood_id = mp.neighbourhood_id
ORDER BY similarity DESC NULLS LAST,
         mp.name,
         mp.place_id
LIMIT :limit;
