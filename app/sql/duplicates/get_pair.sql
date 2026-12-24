-- feature: duplicates
-- category: DQL
-- description: Two places side by side for the comparison page, with the pair's name similarity, distance and dismissal state.
--
-- Parameters
--   :place_a_id, :place_b_id   the two places, in the order the page shows them
--                              (either order; the smaller id need not be first)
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
