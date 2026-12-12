-- feature: core
-- owner: Both
-- category: DQL
-- author: agent
-- description: All neighbourhoods with their district, for select boxes and filters.
SELECT neighbourhood_id,
       district,
       name
FROM neighbourhood
ORDER BY district, name;
