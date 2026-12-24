-- feature: reports
-- category: DQL
-- description: Public places with no approved document, newspaper clipping or photo, with their lifetime and approved submission count.
--
-- Parameters: none
WITH approved_link AS (
    SELECT sp.place_id,
           s.kind
    FROM submission_place sp
    JOIN submission s ON s.submission_id = sp.submission_id
    WHERE s.status = 'approved'
)
SELECT p.place_id,
       pc.name,
       pt.name   AS place_type,
       nb.name   AS neighbourhood,
       nb.district,
       (SELECT count(*)
        FROM approved_link al
        WHERE al.place_id = p.place_id) AS approved_submission_count,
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
WHERE p.status = 'active'
  AND p.review_status = 'approved'
  AND NOT EXISTS (
          SELECT 1
          FROM approved_link al
          WHERE al.place_id = p.place_id
            AND al.kind IN ('document', 'newspaper_clipping', 'photo'))
ORDER BY pc.name,
         p.place_id;
