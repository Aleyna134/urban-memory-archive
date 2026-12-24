-- feature: moderation
-- category: DQL
-- description: Number of pending submissions and of pending active places, for the moderation page header.
--
-- Parameters: none
SELECT (SELECT count(*)
        FROM submission s
        WHERE s.status = 'pending') AS pending_submissions,
       (SELECT count(*)
        FROM place p
        WHERE p.status = 'active'
          AND p.review_status = 'pending') AS pending_places;
