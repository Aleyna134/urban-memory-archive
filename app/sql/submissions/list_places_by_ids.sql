-- feature: submissions
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: The active places among a list of ids, with current name and neighbourhood, for the submission form.
--
-- Parameters
--   :place_ids   array of place ids (bigint[]); may be empty
--
-- Result: one row per id that names an active place, ordered by name
--   place_id, name, neighbourhood, district, review_status
--   (neighbourhood and district are NULL for a place without an address,
--    name is NULL for a place without a primary name)
--
-- Readable places: status = 'active', any review status. A contributor may
-- link a memory to a place that is still pending, for example one they have
-- just added; review_status is returned so the form can say so. Ids of merged
-- or non-existent places are silently left out, so a stale id in the form's
-- URL cannot lead to a link the database would refuse.
--
-- = ANY (array) tests membership in the array; the cast tells PostgreSQL the
-- parameter's type, which matters when an empty list is passed.
SELECT pc.place_id,
       pc.name,
       n.name     AS neighbourhood,
       n.district,
       pc.review_status
FROM place_current pc
LEFT JOIN neighbourhood n ON n.neighbourhood_id = pc.neighbourhood_id
WHERE pc.place_id = ANY (:place_ids::bigint[])
  AND pc.status = 'active'
ORDER BY pc.name,
         pc.place_id;
