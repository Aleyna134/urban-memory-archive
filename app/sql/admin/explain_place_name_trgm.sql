-- feature: admin
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Query plan of a name search, to show the effect of the trigram index place_name_trgm.
--
-- Parameters: none. EXPLAIN cannot take bind parameters reliably, so the search
-- text is written in as a constant.
--
-- Result: one row per line of the plan, in a single text column named
-- "QUERY PLAN" (with a space, as PostgreSQL names it).
--
-- The statement is the name step of search/search_places for the text
-- 'Kervan': a name matches when the search text is word-similar to it
-- (<%, pg_trgm) or occurs in it (LIKE), both compared through search_key, the
-- Turkish-aware lower-case key. The index idx_place_name_trgm is a GIN index on
-- search_key(name) with gin_trgm_ops, which supports both operators.
-- COSTS OFF keeps only the plan's shape, which is what the page compares.
--
-- What the plan shows
--   With the index, on a large enough place_name table: a Bitmap Heap Scan on
--   place_name over a BitmapOr of two Bitmap Index Scans on
--   idx_place_name_trgm, with Index Cond (... %> 'kervan') and
--   (... ~~ '%kervan%'). %> is <% with its operands swapped so that the indexed
--   expression stands on the left.
--   Without the index: Seq Scan on place_name with the same tests as a Filter,
--   applied to every row.
--   On the seed data (68 names, 2 pages) the plan is a Seq Scan with or
--   without the index: reading two pages is cheaper than any index lookup, and
--   the planner chooses by estimated cost. In a test copy of the seeded
--   database with generated non-matching names added, the planner switched to
--   the index at about 3,000 names.
EXPLAIN (COSTS OFF)
SELECT pn.place_id,
       pn.name
FROM place_name pn
WHERE search_key('Kervan') <% search_key(pn.name)
   OR search_key(pn.name) LIKE '%' || search_key('Kervan') || '%';
