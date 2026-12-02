-- feature: map
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: First and last year of the map's year selector, from the lifetimes of public places.
--
-- Parameters: none
--
-- Result: exactly one row
--   min_year   the earliest year in which any public place may have existed
--   max_year   the latest such year
-- Public places: status 'active' and review_status 'approved'.
--
-- How the years are read from possible_period (the widest span a place may have
-- existed in)
--   - First year: the year of lower(possible_period). A lifetime with an unknown
--     earliest start has no lower bound (lower_inf); it says nothing about how
--     early the range should go and is ignored.
--   - Last year: possible_period is end exclusive, so the last day is
--     upper - 1 and the last year is the year of that day. A place that closed
--     on 1985-01-01 has the range [..., 1985-01-01) and its last year is 1984,
--     the same year at which map_places stops showing it.
--   - A lifetime without an upper bound (still open, or end unknown) reaches the
--     present, so its last year is the current year; greatest() keeps a start
--     entered in the future reachable. greatest ignores a NULL argument, which
--     is what lower() gives for an unbounded start.
--   Each place thus has first_year <= last_year, so min_year <= max_year.
--   The extract results are numeric and are cast to int.
--
-- Fallback
--   Aggregates over no rows return NULL. Without any public place both values
--   are the current year; when every public place has an unknown start,
--   min_year falls back to max_year.
WITH public_lifetime AS (
    SELECT CASE WHEN lower_inf(p.possible_period) THEN NULL
                ELSE extract(year FROM lower(p.possible_period))::int
           END AS first_year,
           CASE WHEN upper_inf(p.possible_period)
                THEN greatest(extract(year FROM current_date)::int,
                              extract(year FROM lower(p.possible_period))::int)
                ELSE extract(year FROM upper(p.possible_period) - 1)::int
           END AS last_year
    FROM place p
    WHERE p.status = 'active'
      AND p.review_status = 'approved'
),
bounds AS (
    SELECT min(pl.first_year) AS first_year,
           max(pl.last_year)  AS last_year
    FROM public_lifetime pl
)
SELECT coalesce(b.first_year, b.last_year, extract(year FROM current_date)::int) AS min_year,
       coalesce(b.last_year, extract(year FROM current_date)::int)               AS max_year
FROM bounds b;
