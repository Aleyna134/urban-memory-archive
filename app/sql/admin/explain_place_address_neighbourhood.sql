-- feature: admin
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Query plan of a neighbourhood filter on addresses, to show the effect of the index place_address_neighbourhood.
--
-- Parameters: none. EXPLAIN cannot take bind parameters reliably, so the
-- neighbourhood is written in as a constant.
--
-- Result: one row per line of the plan, in a single text column named
-- "QUERY PLAN" (with a space, as PostgreSQL names it).
--
-- The statement is the neighbourhood filter of search/search_places: the
-- addresses that lie in one neighbourhood, here Cebeci in Mamak. The
-- neighbourhood is found by its unique (district, name) rather than by an id,
-- because ids are generated and differ between databases. The subquery runs
-- once, before the scan (an InitPlan), and its result is compared with
-- neighbourhood_id, the column of the btree index
-- idx_place_address_neighbourhood. COSTS OFF keeps only the plan's shape.
--
-- What the plan shows
--   With the index, on a large enough place_address table: a Bitmap Heap Scan
--   on place_address with a Bitmap Index Scan on
--   idx_place_address_neighbourhood, Index Cond (neighbourhood_id = $0), where
--   $0 is the InitPlan's result.
--   Without the index: Seq Scan on place_address with Filter
--   (neighbourhood_id = $0).
--   On the seed data (60 addresses, 2 pages) the plan is a Seq Scan with or
--   without the index: reading two pages is cheaper than any index lookup. In a
--   test copy of the seeded database with generated addresses spread over 200
--   further neighbourhoods, the planner switched to the index at about 360
--   addresses.
EXPLAIN (COSTS OFF)
SELECT pa.place_id,
       pa.address_text
FROM place_address pa
WHERE pa.neighbourhood_id = (SELECT nb.neighbourhood_id
                             FROM neighbourhood nb
                             WHERE nb.district = 'Mamak'
                               AND nb.name = 'Cebeci');
