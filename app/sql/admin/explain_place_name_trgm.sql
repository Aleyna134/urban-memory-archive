-- feature: admin
-- category: DQL
-- description: Query plan of a name search, to show the effect of the trigram index place_name_trgm.
--
-- Parameters: none. EXPLAIN cannot take bind parameters reliably, so the search
-- text is written in as a constant.
EXPLAIN (COSTS OFF)
SELECT pn.place_id,
       pn.name
FROM place_name pn
WHERE search_key('Kervan') <% search_key(pn.name)
   OR search_key(pn.name) LIKE '%' || search_key('Kervan') || '%';
