-- feature: reports
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Public places with no approved document, newspaper clipping or photo, with their lifetime and approved submission count.
--
-- Parameters: none
--
-- Result: one row per public place without a verified source
--   place_id
--   name                       current primary name (place_current)
--   place_type                 current type name
--   neighbourhood, district    current address
--   approved_submission_count  approved submissions linked to the place; since
--                              none of them is a source, these are memories and
--                              oral accounts (0 when it has none)
--   valid_period, start_earliest, start_latest, end_earliest, end_latest, is_ongoing
--                              the place's lifetime as stored (exact period or
--                              uncertain bounds)
-- Order: name, then place_id.
--
-- Public places only: status 'active' and review_status 'approved'.
--
-- A verified source is an approved submission of kind document,
-- newspaper_clipping or photo linked to the place. Memories and oral accounts
-- are personal testimony and do not count as one. A pending or rejected source
-- does not count either, so a place whose only document is still waiting for
-- review is listed.
--
-- approved_link holds every approved submission link once. The NOT EXISTS
-- subquery is the anti-join "has no approved link of a source kind"; it stops
-- at the first match and returns no columns, which states the question more
-- directly than counting and comparing with zero. The scalar subquery in the
-- select list counts all approved links of the place.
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
