-- feature: admin
-- category: DQL
-- description: Query plan of a neighbourhood filter on addresses, to show the effect of the index place_address_neighbourhood.
--
-- Parameters: none. EXPLAIN cannot take bind parameters reliably, so the
-- neighbourhood is written in as a constant.
EXPLAIN (COSTS OFF)
SELECT pa.place_id,
       pa.address_text
FROM place_address pa
WHERE pa.neighbourhood_id = (SELECT nb.neighbourhood_id
                             FROM neighbourhood nb
                             WHERE nb.district = 'Mamak'
                               AND nb.name = 'Cebeci');
