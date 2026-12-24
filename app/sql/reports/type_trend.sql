-- feature: reports
-- category: DQL
-- description: Place-type trend in one neighbourhood over the last 20 years, per type and year, with the change from the first to the last year.
--
-- Parameters
--   :neighbourhood_id  the neighbourhood the report is about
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
