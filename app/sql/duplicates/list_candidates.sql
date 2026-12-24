-- feature: duplicates
-- category: DQL
-- description: Pairs of active places whose names are similar and whose current locations are close, best match first.
--
-- Parameters
--   :min_similarity   lowest name similarity of a candidate pair, 0 to 1; default 0.5,
--                     values below 0.3 act as 0.3 (the threshold of the % operator)
--   :max_km           largest distance between the two current locations, in
--                     kilometres; default 0.5
WITH name_pair AS (
    SELECT na.place_id AS place_a_id,
           nb.place_id AS place_b_id,
           na.name     AS name_a,
           nb.name     AS name_b,
           similarity(search_key(na.name), search_key(nb.name)) AS score
    FROM place_name AS na
    JOIN place_name AS nb
      ON nb.place_id > na.place_id
     AND search_key(nb.name) % search_key(na.name)
    JOIN place AS pa ON pa.place_id = na.place_id
    JOIN place AS pb ON pb.place_id = nb.place_id
    WHERE pa.status = 'active'
      AND pb.status = 'active'
      AND pa.review_status <> 'rejected'
      AND pb.review_status <> 'rejected'
      AND similarity(search_key(na.name), search_key(nb.name)) >= :min_similarity::real
),
best_pair AS (
    SELECT DISTINCT ON (place_a_id, place_b_id)
           place_a_id,
           place_b_id,
           name_a,
           name_b,
           score
    FROM name_pair
    ORDER BY place_a_id, place_b_id, score DESC, name_a, name_b
),
located_pair AS (
    SELECT bp.place_a_id,
           ca.name          AS place_a_name,
           ca.review_status AS place_a_review_status,
           bp.place_b_id,
           cb.name          AS place_b_name,
           cb.review_status AS place_b_review_status,
           bp.name_a,
           bp.name_b,
           bp.score,
           haversine_km(ca.latitude, ca.longitude, cb.latitude, cb.longitude) AS km
    FROM best_pair AS bp
    JOIN place_current AS ca ON ca.place_id = bp.place_a_id
    JOIN place_current AS cb ON cb.place_id = bp.place_b_id
)
SELECT lp.place_a_id,
       lp.place_a_name,
       lp.place_a_review_status,
       lp.place_b_id,
       lp.place_b_name,
       lp.place_b_review_status,
       lp.name_a                   AS best_name_a,
       lp.name_b                   AS best_name_b,
       round(lp.score::numeric, 3) AS similarity,
       round(lp.km::numeric, 3)    AS distance_km
FROM located_pair AS lp
WHERE lp.km <= :max_km::double precision
  AND NOT EXISTS (SELECT 1
                  FROM duplicate_dismissal AS dd
                  WHERE dd.place_a_id = lp.place_a_id
                    AND dd.place_b_id = lp.place_b_id)
ORDER BY lp.score DESC,
         lp.km,
         lp.place_a_id,
         lp.place_b_id;
