-- feature: moderation
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Number of pending submissions and of pending active places, for the moderation page header.
--
-- Parameters: none
--
-- Result: exactly one row
--   pending_submissions   submissions with status = 'pending'
--   pending_places        places with status = 'active' and review_status = 'pending'
--
-- The conditions are the same as in list_pending_submissions (without a kind
-- filter) and list_pending_places, so the numbers match the lengths of the two
-- lists. A merged place that was still pending is not counted.
--
-- Two scalar subqueries in a SELECT without FROM always give one row, and
-- count(*) gives 0, not NULL, when nothing is pending.
SELECT (SELECT count(*)
        FROM submission s
        WHERE s.status = 'pending') AS pending_submissions,
       (SELECT count(*)
        FROM place p
        WHERE p.status = 'active'
          AND p.review_status = 'pending') AS pending_places;
