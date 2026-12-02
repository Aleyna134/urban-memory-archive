-- feature: duplicates
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Two places side by side for the comparison page, with the pair's name similarity, distance and dismissal state.
--
-- Parameters
--   :place_a_id, :place_b_id   the two places, in the order the page shows them
--                              (either order; the smaller id need not be first)
--
-- Result: two rows, the place :place_a_id first (side 'a'), then :place_b_id
-- (side 'b'). Fewer rows when an id does not exist or both ids are the same;
-- the route treats anything but two rows as "not found".
--   side                       'a' or 'b'
--   place_id, status, merged_into_id, review_status, description
--   current_name               current primary name (place_current)
--   place_type_id, type_name   current type
--   neighbourhood_id, district, neighbourhood_name,
--   address_text, latitude, longitude
--                              current address
--   valid_period, start_earliest, start_latest, end_earliest, end_latest,
--   is_ongoing                 the lifetime as stored (for the period filter)
--   name_count, address_count, type_count
--                              number of history rows of each kind
--   submission_count           submissions linked to the place, any status
--   approved_submission_count  of those, the approved ones
--   created_by, created_by_username, created_at
--   similarity                 best similarity between any name of A and any
--                              name of B, compared through search_key() as in
--                              duplicates/list_candidates; rounded to 3
--                              decimals; NULL when a place has no names.
--                              The same value on both rows.
--   distance_km                distance between the current coordinates,
--                              rounded to the metre; NULL when a place has no
--                              address. The same value on both rows.
--   is_dismissed               a curator has recorded that the two are not the
--                              same place. The same value on both rows.
--
-- Any status and review status: the page is reached from the candidate list,
-- but an id typed into the URL may be a merged or rejected place. The route
-- offers the merge buttons only when both are active (merge_places checks
-- again and refuses otherwise).
--
-- Why two rows and not one row with a_ and b_ columns: the place columns are
-- written once instead of twice, and the template shows both places with the
-- same markup in a loop. The three pair columns are computed once in pair_info
-- and repeated on both rows.
--
-- The counts are scalar subqueries: each counts the rows of one table for one
-- place through that table's place_id index. Joining the four tables and
-- grouping would multiply the rows (3 names x 2 addresses x ...) and require
-- count(DISTINCT ...).
--
-- duplicate_dismissal stores a pair with the smaller id first, so the lookup
-- uses least() and greatest() of the two parameters.
WITH pair_info AS (
    SELECT (SELECT max(similarity(search_key(na.name), search_key(nb.name)))
            FROM place_name AS na
            CROSS JOIN place_name AS nb
            WHERE na.place_id = :place_a_id
              AND nb.place_id = :place_b_id) AS score,
           (SELECT haversine_km(ca.latitude, ca.longitude, cb.latitude, cb.longitude)
            FROM place_current AS ca
            CROSS JOIN place_current AS cb
            WHERE ca.place_id = :place_a_id
              AND cb.place_id = :place_b_id) AS km,
           EXISTS (SELECT 1
                   FROM duplicate_dismissal AS dd
                   WHERE dd.place_a_id = least(:place_a_id::bigint, :place_b_id::bigint)
                     AND dd.place_b_id = greatest(:place_a_id::bigint, :place_b_id::bigint))
               AS is_dismissed
)
SELECT CASE WHEN p.place_id = :place_a_id THEN 'a' ELSE 'b' END AS side,
       p.place_id,
       p.status,
       p.merged_into_id,
       p.review_status,
       p.description,
       cur.name             AS current_name,
       cur.place_type_id,
       pt.name              AS type_name,
       cur.neighbourhood_id,
       nb.district,
       nb.name              AS neighbourhood_name,
       cur.address_text,
       cur.latitude,
       cur.longitude,
       p.valid_period,
       p.start_earliest,
       p.start_latest,
       p.end_earliest,
       p.end_latest,
       p.is_ongoing,
       (SELECT count(*) FROM place_name AS x WHERE x.place_id = p.place_id)            AS name_count,
       (SELECT count(*) FROM place_address AS x WHERE x.place_id = p.place_id)         AS address_count,
       (SELECT count(*) FROM place_type_assignment AS x WHERE x.place_id = p.place_id) AS type_count,
       (SELECT count(*)
        FROM submission_place AS sp
        WHERE sp.place_id = p.place_id)                                                AS submission_count,
       (SELECT count(*)
        FROM submission_place AS sp
        JOIN submission AS s ON s.submission_id = sp.submission_id
        WHERE sp.place_id = p.place_id
          AND s.status = 'approved')                                                   AS approved_submission_count,
       p.created_by,
       u.username           AS created_by_username,
       p.created_at,
       round(pi.score::numeric, 3) AS similarity,
       round(pi.km::numeric, 3)    AS distance_km,
       pi.is_dismissed
FROM place AS p
JOIN place_current AS cur ON cur.place_id = p.place_id
LEFT JOIN place_type AS pt ON pt.place_type_id = cur.place_type_id
LEFT JOIN neighbourhood AS nb ON nb.neighbourhood_id = cur.neighbourhood_id
LEFT JOIN app_user AS u ON u.user_id = p.created_by
CROSS JOIN pair_info AS pi
WHERE p.place_id IN (:place_a_id, :place_b_id)
  AND :place_a_id::bigint <> :place_b_id::bigint
ORDER BY (p.place_id = :place_a_id) DESC;
