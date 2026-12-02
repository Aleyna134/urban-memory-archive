-- feature: map
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Public places confirmed or possibly active in a year, with the name, address and type they had then.
--
-- Parameters
--   :year            calendar year shown on the map
--   :place_type_id   only places that had this type in :year; NULL = all types
--
-- Result: one row per public place (status 'active' and review_status 'approved')
-- that was confirmed or possibly active in :year and can be drawn
--   place_id
--   name             the name valid in :year: a primary name when one
--                    overlaps the year, otherwise an alias that does
--   latitude, longitude, address_text, neighbourhood, district
--                    the address valid in :year; all from the same address row
--   place_type_id, place_type
--                    the type valid in :year; with :place_type_id, that type
--   certainty        'confirmed' or 'possible', from the place's lifetime
-- Order: place_id.
--
-- Year span and certainty
--   The year span is daterange(make_date(Y,1,1), make_date(Y+1,1,1)), end
--   exclusive. A place is on the map when its possible_period overlaps the span
--   (&&); nothing outside possible_period is shown. certainty is 'confirmed'
--   when its certain_period overlaps the span, otherwise 'possible'. A place
--   with an uncertain lifetime is therefore 'possible' in the years of its start
--   and end windows and 'confirmed' in the years between them. A place whose
--   lifetime is unknown has an unbounded possible_period and an empty
--   certain_period, so it is 'possible' in every year.
--
-- "Valid in the year" for name, address and type
--   Each comes from a LATERAL subquery that looks at that place's history rows
--   whose possible_period overlaps the span and keeps one row (LIMIT 1):
--   1. a row whose certain_period overlaps the span comes first, so a fact that
--      definitely held that year beats one that only may have held;
--   2. then the most recent row, ordered exactly as the place_current view does:
--      still in use, then no known end, then the latest end, then the latest start;
--   3. then the highest id, so that the choice never depends on the physical
--      order of rows.
--   In the year of a rename or a move both rows overlap the year; when both are
--   certain the newer one is shown, and the place still gives one row.
--   Names: aliases are considered as well, but is_primary is the first sort key,
--   so any primary name of the year wins over every alias. An alias is shown
--   only when no primary name overlaps the year but an alias does. This happens
--   after a merge: a source's primary name that conflicts with the target's is
--   kept as an alias, and for the source's years that alias is the name the
--   place had, while the target's current name may only start later.
--   When no row of a kind overlaps the year (the history is sparser than the
--   lifetime), the place's current value from place_current is used instead
--   (for the name, the current primary name).
--   name and place_type_id are NOT NULL in their tables, so a NULL from the
--   subquery means "no row" and coalesce picks the current value. For the
--   address all four columns are taken from the year's row when one was found
--   and from the current address otherwise (address_text may itself be NULL, so
--   coalesce column by column could mix two addresses).
--
-- Left out
--   A place with no address row at all has no coordinates and cannot be drawn;
--   the outer WHERE drops it. A place with no name overlapping the year and no
--   primary name at all has name NULL, and one with no type has place_type_id
--   and place_type NULL (it is excluded only when :place_type_id is given).
--
-- Type filter
--   A place passes when one of its type rows has type :place_type_id and a
--   possible_period overlapping the year span. The current type is never used
--   for filtering: a cinema that became a shopping arcade appears under cinemas
--   in its cinema years and under arcades in its arcade years, and in a year
--   for which no type row exists (when the map shows the current type) it
--   appears under no type filter at all.
--   In the year of the change both type rows overlap the span, and the place
--   passes the filter for either type. To show the type it was filtered on, the
--   type LATERAL puts "is the filtered type" first in its ORDER BY:
--     (pta.place_type_id IS NOT DISTINCT FROM :place_type_id) DESC
--   The filter then only has to test the type of the chosen row (year_type_id,
--   NULL when no type row overlaps the year). Without :place_type_id that key
--   is false for every row (place_type_id is NOT NULL, and nothing is "not
--   distinct from" NULL except NULL), so it does not change the order and the
--   unfiltered map shows the usual type of the year.
--
-- Index
--   The year test p.possible_period && span can be answered by the
--   admin-managed GiST index place_possible_period (idx_place_possible_period,
--   GiST (possible_period) on place), created with
--   create_managed_index('place_possible_period', admin_id).
--   The year span is built from :year alone, so the planner folds it into a
--   constant and the test appears in the plan as
--   (possible_period && '[1985-01-01,1986-01-01)'::daterange).
--   EXPLAIN ANALYZE on generated public places opened between 1900 and 2019,
--   open 5 to 54 years or still open, each with one name, address and type:
--   - 5,000 places, with or without the index: Seq Scan on place with the year
--     test, status and review status as a Filter, about 3 ms. 1985 keeps 1,714
--     places, 1902 keeps 123. The planner never chose the GiST index at this
--     size, not even with enable_seqscan off (it then read place through its
--     primary key instead): at this size reading the whole table is cheap.
--   - 50,000 places without the index: Parallel Seq Scan, about 11 ms.
--   - 50,000 places with the index, 1902 (1,266 places, 2.5 %): Bitmap Index Scan
--     on idx_place_possible_period with Index Cond (possible_period && span),
--     then a Bitmap Heap Scan; about 3 ms instead of 11.
--   - 50,000 places with the index, 1985 (17,049 places, a third of the
--     table): the planner kept the sequential scan, correctly; forcing the
--     index made the query slower.
--   Either way the year filter is a small part of the total. Every place on the
--   map costs six LATERAL lookups by place_id (three here, three inside
--   place_current), each with a small sort: 80 ms for the 1,714 places of 1985
--   among 5,000, about 2.4 s for 17,049 places among 50,000. The index pays
--   off for years in which few places existed.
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
