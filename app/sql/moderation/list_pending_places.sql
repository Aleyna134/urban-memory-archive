-- feature: moderation
-- category: DQL
-- description: Active places waiting for review, oldest first, with current name, type, neighbourhood, creator, age and lifetime.
--
-- Parameters: none
SELECT p.place_id,
       pc.name,
       pt.name                AS place_type,
       nb.district,
       nb.name                AS neighbourhood,
       p.description,
       p.created_at,
       now() - p.created_at   AS age,
       creator.username       AS creator_username,
       p.valid_period,
       p.start_earliest,
       p.start_latest,
       p.end_earliest,
       p.end_latest,
       p.is_ongoing
FROM place p
JOIN place_current pc      ON pc.place_id = p.place_id
LEFT JOIN place_type pt    ON pt.place_type_id = pc.place_type_id
LEFT JOIN neighbourhood nb ON nb.neighbourhood_id = pc.neighbourhood_id
LEFT JOIN app_user creator ON creator.user_id = p.created_by
WHERE p.status = 'active'
  AND p.review_status = 'pending'
ORDER BY p.created_at,
         p.place_id;
