-- feature: map
-- category: DQL
-- description: First and last year of the map's year selector, from the lifetimes of public places.
--
-- Parameters: none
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
