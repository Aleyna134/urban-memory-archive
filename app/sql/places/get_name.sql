-- feature: places
-- category: DQL
-- description: One name history row of a place, for pre-filling its edit form.
--
-- Parameters
--   :place_name_id   the row
--   :place_id        the place the row must belong to
SELECT place_name_id,
       place_id,
       name,
       is_primary,
       valid_period,
       start_earliest,
       start_latest,
       end_earliest,
       end_latest,
       is_ongoing
FROM place_name
WHERE place_name_id = :place_name_id
  AND place_id = :place_id;
