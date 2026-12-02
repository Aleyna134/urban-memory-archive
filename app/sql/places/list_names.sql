-- feature: places
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Every name history row of a place (primary names and aliases) in timeline order.
--
-- Parameters
--   :place_id   the place
--
-- Result: one row per name row
--   place_name_id, name, is_primary,
--   valid_period, start_earliest, start_latest, end_earliest, end_latest,
--   is_ongoing       the period as stored, for the period form and for
--                    describe_period
--
-- Order, like a timeline
--   1. lower(possible_period): the earliest day the name may have been in use.
--      possible_period is the generated column; its lower bound is the exact
--      start or start_earliest, and NULL when the start is unknown
--      (NULLS LAST puts those rows at the end).
--   2. start_latest: among rows with an unknown earliest start, "in use by
--      1950" comes before "in use by 1990".
--   3. place_name_id: a stable tie-break, the row entered first comes first.
SELECT place_name_id,
       name,
       is_primary,
       valid_period,
       start_earliest,
       start_latest,
       end_earliest,
       end_latest,
       is_ongoing
FROM place_name
WHERE place_id = :place_id
ORDER BY lower(possible_period) NULLS LAST,
         start_latest NULLS LAST,
         place_name_id;
