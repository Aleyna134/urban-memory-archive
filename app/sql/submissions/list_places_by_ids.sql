-- feature: submissions
-- category: DQL
-- description: The places among a list of ids that the viewer may attach something to, with current name and neighbourhood, for the place pickers.
--
-- Parameters
--   :place_ids   array of place ids (bigint[]); may be empty
--   :viewer_id   the logged-in user filling in the form; NULL for an anonymous
--                visitor
SELECT pc.place_id,
       pc.name,
       n.name     AS neighbourhood,
       n.district,
       pc.review_status
FROM place_current pc
JOIN place p ON p.place_id = pc.place_id
LEFT JOIN neighbourhood n ON n.neighbourhood_id = pc.neighbourhood_id
WHERE pc.place_id = ANY (:place_ids::bigint[])
  AND pc.status = 'active'
  AND pc.review_status <> 'rejected'
  AND (   pc.review_status = 'approved'
       OR p.created_by = :viewer_id
       OR EXISTS (SELECT 1
                  FROM app_user AS viewer
                  WHERE viewer.user_id = :viewer_id
                    AND viewer.is_active
                    AND viewer.role IN ('curator', 'admin')))
ORDER BY pc.name,
         pc.place_id;
