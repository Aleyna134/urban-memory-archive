-- feature: admin
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Query plan of the map's year filter, to show the effect of the GiST index place_possible_period.
--
-- Parameters: none. EXPLAIN cannot take bind parameters reliably, so the year
-- is written in as a constant.
--
-- Result: one row per line of the plan, in a single text column named
-- "QUERY PLAN" (with a space, as PostgreSQL names it).
--
-- The statement is the year filter of map/map_places for 1940: public places
-- (status 'active', review_status 'approved') whose possible_period overlaps
-- the year span daterange(1940-01-01, 1941-01-01) with the range operator &&.
-- The GiST index idx_place_possible_period on place (possible_period) answers
-- && directly. A year with few places is chosen because an index only pays off
-- when it leaves out most of the table. COSTS OFF keeps only the plan's shape.
--
-- What the plan shows
--   With the index, on a large enough place table: a Bitmap Heap Scan on place
--   with a Bitmap Index Scan on idx_place_possible_period, Index Cond
--   (possible_period && '[1940-01-01,1941-01-01)'); status and review_status
--   are checked as a Filter on the rows the index returned.
--   Without the index: Seq Scan on place with all three tests as a Filter.
--   On the seed data (59 places, 3 pages) the plan is a Seq Scan with or
--   without the index: reading three pages is cheaper than any index lookup.
--   In a test copy of the seeded database with generated places of later
--   decades added, the planner switched to the index at about 360 places.
EXPLAIN (COSTS OFF)
SELECT p.place_id
FROM place p
WHERE p.status = 'active'
  AND p.review_status = 'approved'
  AND p.possible_period && daterange(make_date(1940, 1, 1), make_date(1941, 1, 1));
