-- feature: core
-- category: DQL
-- description: Place types for select boxes and filters; optionally including deactivated ones.
--
-- Parameters
--   :include_inactive   true = every type, false = only types that can still be
--                       assigned to a place
SELECT place_type_id,
       code,
       name,
       is_active
FROM place_type
WHERE is_active OR :include_inactive
ORDER BY name;
