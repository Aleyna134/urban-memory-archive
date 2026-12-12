-- feature: core
-- owner: Both
-- category: DQL
-- author: agent
-- description: Place types for select boxes and filters; optionally including deactivated ones.
--
-- :include_inactive  false = only types that can still be assigned to a place
--                    true  = every type (filters over historical data need them)
SELECT place_type_id,
       code,
       name,
       is_active
FROM place_type
WHERE is_active OR :include_inactive
ORDER BY name;
