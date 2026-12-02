-- feature: reports
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Public places with the most approved submissions, with the count of each submission kind.
--
-- Parameters
--   :limit   maximum number of places (top N); NULL = all places with at least
--            one approved submission
--
-- Result: one row per public place with at least one approved submission
--   place_id
--   name                       current primary name (place_current)
--   place_type                 current type name
--   neighbourhood, district    current address
--   submission_count           approved submissions linked to the place
--   memory_count, oral_account_count, photo_count, document_count,
--   newspaper_clipping_count   the same count split by submission kind; they
--                              add up to submission_count
-- Order: submission_count descending, then name, then place_id, so that places
-- with equal counts always come out in the same order and LIMIT cuts the list
-- at the same place every time.
--
-- Public places only: status 'active' and review_status 'approved'. Pending
-- and rejected submissions are not counted. A submission linked to several
-- places counts once for each of them. A merged place is not listed: the merge
-- re-points its submission links to the target, where they are counted.
--
-- approved_count aggregates the links first, one row per place, and only then
-- joins the names and addresses, so place_current is read once per counted
-- place rather than once per submission. count(*) FILTER (WHERE ...) counts the
-- rows of the group that satisfy the condition, which gives the breakdown by
-- kind in the same pass as the total. The inner join with approved_count is
-- what leaves out places with no approved submission.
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
