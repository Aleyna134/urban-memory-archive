-- feature: reports
-- category: DQL
-- description: Public places with the most approved submissions, with the count of each submission kind.
--
-- Parameters
--   :limit   maximum number of places (top N); NULL = all places with at least
--            one approved submission
WITH approved_count AS (
    SELECT sp.place_id,
           count(*)                                               AS submission_count,
           count(*) FILTER (WHERE s.kind = 'memory')              AS memory_count,
           count(*) FILTER (WHERE s.kind = 'oral_account')        AS oral_account_count,
           count(*) FILTER (WHERE s.kind = 'photo')               AS photo_count,
           count(*) FILTER (WHERE s.kind = 'document')            AS document_count,
           count(*) FILTER (WHERE s.kind = 'newspaper_clipping')  AS newspaper_clipping_count
    FROM submission_place sp
    JOIN submission s ON s.submission_id = sp.submission_id
    WHERE s.status = 'approved'
    GROUP BY sp.place_id
)
SELECT p.place_id,
       pc.name,
       pt.name   AS place_type,
       nb.name   AS neighbourhood,
       nb.district,
       ac.submission_count,
       ac.memory_count,
       ac.oral_account_count,
       ac.photo_count,
       ac.document_count,
       ac.newspaper_clipping_count
FROM approved_count ac
JOIN place p               ON p.place_id = ac.place_id
JOIN place_current pc      ON pc.place_id = p.place_id
LEFT JOIN place_type pt    ON pt.place_type_id = pc.place_type_id
LEFT JOIN neighbourhood nb ON nb.neighbourhood_id = pc.neighbourhood_id
WHERE p.status = 'active'
  AND p.review_status = 'approved'
ORDER BY ac.submission_count DESC,
         pc.name,
         p.place_id
LIMIT :limit;
