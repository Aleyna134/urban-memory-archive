-- feature: submissions
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: The places among a list of ids that the viewer may attach something to, with current name and neighbourhood, for the place pickers.
--
-- Parameters
--   :place_ids   array of place ids (bigint[]); may be empty
--   :viewer_id   the logged-in user filling in the form; NULL for an anonymous
--                visitor
--
-- Result: one row per id that names a place the viewer may choose, ordered by
-- name
--   place_id, name, neighbourhood, district, review_status
--   (neighbourhood and district are NULL for a place without an address,
--    name is NULL for a place without a primary name)
--
-- Used by the submission form and the collection edit page to show the places
-- chosen so far. A place is returned only when
--   it is active (status = 'active'): ids of merged or non-existent places are
--   silently left out, so a stale id in the form's URL cannot lead to a link
--   the database would refuse;
--   it is not rejected: nothing new is attached to a rejected place, whoever
--   the viewer is;
--   the viewer may see it: it is approved, or the viewer created it (a
--   contributor may link a memory to a place they have just added and that
--   still awaits review), or the viewer is an active curator or admin (the
--   same app_user test the database function assert_role makes). Another
--   user's pending place stays hidden from a contributor, as it is on every
--   public page.
-- review_status is returned so the form can mark a pending place.
--
-- For an anonymous viewer :viewer_id is NULL: created_by = NULL is never true
-- and the EXISTS finds no user, so only approved places remain.
-- place_current does not carry created_by, so place is joined for it.
--
-- = ANY (array) tests membership in the array; the cast tells PostgreSQL the
-- parameter's type, which matters when an empty list is passed.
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
