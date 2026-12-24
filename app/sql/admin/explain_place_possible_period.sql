-- feature: admin
-- category: DQL
-- description: Query plan of the map's year filter, to show the effect of the GiST index place_possible_period.
--
-- Parameters: none. EXPLAIN cannot take bind parameters reliably, so the year
-- is written in as a constant.
EXPLAIN (COSTS OFF)
SELECT p.place_id
FROM place p
WHERE p.status = 'active'
  AND p.review_status = 'approved'
  AND p.possible_period && daterange(make_date(1940, 1, 1), make_date(1941, 1, 1));
