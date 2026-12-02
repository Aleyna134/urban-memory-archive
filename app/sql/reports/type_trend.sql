-- feature: reports
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Place-type trend in one neighbourhood over the last 20 years, per type and year, with the change from the first to the last year.
--
-- Parameters
--   :neighbourhood_id  the neighbourhood the report is about
--
-- Result: one row per (type, year) for every year of the window, for each type
-- that has at least one counted place in the neighbourhood in some year of it
--   place_type_id, place_type   the type (its current display name)
--   year                        calendar year, from current year - 19 to current year
--   confirmed_count             places confirmed under this type here in this year
--   possible_count              places possibly here under this type in this year,
--                               not confirmed; the two columns never overlap
--   first_year_total            confirmed_count + possible_count of the first year
--                               of the window, repeated on every row of the type
--   last_year_total             the same for the last year (the current year)
--   change                      last_year_total - first_year_total
--   trend                       'declined' (change below 0), 'grew' (above 0) or
--                               'unchanged'
-- Order: type name, type id, year.
--
-- Public places only: status 'active' and review_status 'approved'.
--
-- The window
--   generate_series produces the 20 years ending with the current year in
--   Europe/Istanbul. now() AT TIME ZONE 'Europe/Istanbul' gives the local
--   wall-clock time there, so the year does not depend on the session's time
--   zone; the type_trend report view computes it with the same expression, so
--   the live report and the published view always cover the same years.
--   The year span of Y is daterange(make_date(Y,1,1), make_date(Y+1,1,1)): from
--   1 January inclusive to the next 1 January exclusive.
--
-- Counting rule (the same as the type_trend report view, restricted to one
-- neighbourhood)
--   The report follows the history tables, not place_current: a cinema that
--   became an arcade in the middle of the window counts as a cinema before the
--   change and as an arcade after it, and under both in the year of the change.
--   A place that moved away stops counting here once its address row in this
--   neighbourhood has ended.
--   For year Y a place is counted under a type when all three overlap the span:
--     the place's lifetime   place.possible_period
--     a type row             place_type_assignment.possible_period, of that type
--     an address row         place_address.possible_period, in this neighbourhood
--   It is confirmed when the certain_period of the place, of that type row and
--   of that address row all overlap the span, and possible otherwise.
--   A place can match several row combinations in one year (two address rows in
--   the same neighbourhood, or two rows of the same type), so place_in_year
--   groups by (year, type, place): each place is counted once per type and year,
--   and bool_or makes it confirmed when any one combination is fully certain.
--
-- Zero-filled years
--   reported_type lists the types that occur at all. Crossing it with every year
--   and LEFT JOINing the counted places gives a row for each year, with 0 where
--   nothing was counted, so the chart can draw a continuous line. In such a
--   year the LEFT JOIN supplies one row of NULLs: its is_confirmed is NULL,
--   which passes neither FILTER, and count(piy.place_id) skips NULLs as well,
--   so both counts are 0.
--
-- First and last year
--   first_value and last_value read one row of each type's window ordered by
--   year. The frame is stated in full (ROWS BETWEEN UNBOUNDED PRECEDING AND
--   UNBOUNDED FOLLOWING) because the default frame of an ordered window ends at
--   the current row, and last_value would then return the current row's total
--   instead of the last year's. Every type has a row for both years thanks to
--   the zero-filling, so these are always the window's first and last year.
--
-- Performance
--   No index is needed at the size of a city archive. EXPLAIN ANALYZE on the
--   seed data (60 address rows, 25 of them in the busiest neighbourhood) showed:
--   a Seq Scan on place_address with Filter (neighbourhood_id = ...), since
--   there is no index on that column unless the managed index
--   place_address_neighbourhood has been created; a nested loop over the 20 years with the
--   range tests as Join Filters; Index Scans on place_type_assignment_place_idx
--   and place_pkey to reach the type rows and the place; 1.4 ms in total. The
--   work grows with the number of address rows in one neighbourhood times 20.
WITH report_year AS (
    SELECT g.year,
           daterange(make_date(g.year, 1, 1), make_date(g.year + 1, 1, 1)) AS span
    FROM generate_series(extract(year FROM now() AT TIME ZONE 'Europe/Istanbul')::int - 19,
                         extract(year FROM now() AT TIME ZONE 'Europe/Istanbul')::int) AS g (year)
),
place_in_year AS (
    SELECT y.year,
           ta.place_type_id,
           p.place_id,
           bool_or(    p.certain_period  && y.span
                   AND ta.certain_period && y.span
                   AND pa.certain_period && y.span) AS is_confirmed
    FROM report_year y
    JOIN place p
      ON p.possible_period && y.span
    JOIN place_type_assignment ta
      ON ta.place_id = p.place_id
     AND ta.possible_period && y.span
    JOIN place_address pa
      ON pa.place_id = p.place_id
     AND pa.possible_period && y.span
     AND pa.neighbourhood_id = :neighbourhood_id
    WHERE p.status = 'active'
      AND p.review_status = 'approved'
    GROUP BY y.year, ta.place_type_id, p.place_id
),
reported_type AS (
    SELECT DISTINCT place_type_id
    FROM place_in_year
),
yearly_count AS (
    SELECT rt.place_type_id,
           y.year,
           count(piy.place_id) FILTER (WHERE piy.is_confirmed)     AS confirmed_count,
           count(piy.place_id) FILTER (WHERE NOT piy.is_confirmed) AS possible_count
    FROM reported_type rt
    CROSS JOIN report_year y
    LEFT JOIN place_in_year piy
           ON piy.place_type_id = rt.place_type_id
          AND piy.year = y.year
    GROUP BY rt.place_type_id, y.year
),
type_summary AS (
    SELECT yc.place_type_id,
           yc.year,
           yc.confirmed_count,
           yc.possible_count,
           first_value(yc.confirmed_count + yc.possible_count) OVER type_years AS first_year_total,
           last_value(yc.confirmed_count + yc.possible_count)  OVER type_years AS last_year_total
    FROM yearly_count yc
    WINDOW type_years AS (PARTITION BY yc.place_type_id
                          ORDER BY yc.year
                          ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
)
SELECT ts.place_type_id,
       pt.name                                   AS place_type,
       ts.year,
       ts.confirmed_count,
       ts.possible_count,
       ts.first_year_total,
       ts.last_year_total,
       ts.last_year_total - ts.first_year_total  AS change,
       CASE
           WHEN ts.last_year_total < ts.first_year_total THEN 'declined'
           WHEN ts.last_year_total > ts.first_year_total THEN 'grew'
           ELSE 'unchanged'
       END                                       AS trend
FROM type_summary ts
JOIN place_type pt ON pt.place_type_id = ts.place_type_id
ORDER BY pt.name, ts.place_type_id, ts.year;
