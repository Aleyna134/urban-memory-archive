-- feature: duplicates
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Pairs of active places whose names are similar and whose current locations are close, best match first.
--
-- Parameters
--   :min_similarity   lowest name similarity that makes a pair a candidate,
--                     0 to 1. Default 0.5 (see "Thresholds"). Values below 0.3
--                     act as 0.3: the index-assisted pre-filter (the %
--                     operator, see "Name step") only lets through names
--                     whose similarity is at least pg_trgm's
--                     similarity_threshold, 0.3, which the application never
--                     changes.
--   :max_km           largest distance between the two current locations, in
--                     kilometres. Default 0.5.
--
-- Result: one row per candidate pair
--   place_a_id, place_a_name, place_a_review_status
--                     the place with the smaller id: its current primary name
--                     (from place_current) and review status
--   place_b_id, place_b_name, place_b_review_status
--                     the same for the place with the larger id
--   best_name_a, best_name_b
--                     the names of A and of B that scored best against each
--                     other; may be a former name or an alias, so they can
--                     differ from the current names
--   similarity        similarity of best_name_a and best_name_b, 0 to 1,
--                     rounded to 3 decimals
--   distance_km       distance between the current coordinates, rounded to
--                     the metre (3 decimals)
--
-- Order: similarity descending, then distance ascending, then the two ids.
-- The thresholds are applied to the unrounded values. :min_similarity is cast
-- to real, the type similarity() returns, so that 0.35 is compared as the
-- same real number a score of exactly 0.35 is stored as (as double precision
-- it would be slightly larger and that score would fail the test).
--
-- Which places (curator screen)
--   status = 'active' with any review status except 'rejected'. A pending
--   place is the usual duplicate (a contributor entered a place the archive
--   already has), so it must be found. A rejected place is left out because
--   merge_places refuses it: a pair that cannot be merged is not a useful
--   candidate. Merged places are left out because they are no longer places
--   of their own (their names have moved to the target anyway).
--
-- Each pair once
--   The join condition nb.place_id > na.place_id keeps only the orientation
--   with the smaller id first, which is also how duplicate_dismissal stores a
--   pair. A pair can match through several name combinations (a former name
--   of A against an alias of B, ...): name_pair has one row per combination,
--   and DISTINCT ON (place_a_id, place_b_id) in best_pair keeps the
--   best-scoring one.
--
-- Name step: similarity, not word_similarity
--   Names are compared through search_key() on both sides, so letter case and
--   the Turkish letters do not matter ('KIZILAY KİTABEVİ' and 'Kizilay
--   Kitabevi' have the same key).
--   similarity(x, y) compares the two whole names and is symmetric, which is
--   the question here: are these two names the same name, perhaps misspelled?
--   word_similarity(x, y) asks whether x appears somewhere inside y. That is
--   right for a search box, but for duplicates it would pair every short name
--   with any longer name containing it ('Durak' with 'Durak Plak' scores 1),
--   and it gives a different score for (A, B) than for (B, A).
--   Names sharing only a common word score fairly high: two different
--   cinemas ending in 'Sineması' reach 0.35 to 0.55, two kafes about 0.25.
--
-- Name step first, distance second
--   haversine_km cannot use an index, so the query first finds name pairs that
--   are similar enough and computes the distance only for those. The test
--     search_key(nb.name) % search_key(na.name)
--   is pg_trgm's similarity operator (true when similarity is at least
--   similarity_threshold, 0.3). Unlike a function call it can be answered by
--   the trigram index, so for each name the index returns only the names that
--   share enough trigrams with it. The explicit "similarity(...) >=
--   :min_similarity" then applies the requested threshold to that short list.
--
-- Index (admin-managed place_name_trgm: idx_place_name_trgm, GIN
-- (search_key(name) gin_trgm_ops) on place_name)
--   EXPLAIN ANALYZE on the seeded database (67 names, defaults 0.5 / 0.5):
--   - Without the index: a Nested Loop over both copies of place_name with
--     the name tests as a Join Filter. Every name is compared with every
--     other: "Rows Removed by Join Filter: 4481" for 8 matching name pairs.
--     About 30 ms in total.
--   - With the index (created inside a rolled-back transaction): for each
--     name a Bitmap Index Scan on idx_place_name_trgm with Index Cond
--     (search_key(name) % search_key(nb.name)) returns about 8 rows, and only
--     those reach the similarity test. About 10 ms in total.
--   At this size both are fast; what grows is the number of comparisons. A
--   rolled-back test with 5,000 generated places, each named a random word
--   plus one of five common words ('Sineması', 'Kahvesi', ...), showed:
--   - without the index every name is compared with every other, about 25
--     million similarity tests: 235 s;
--   - with the index the trigram lookup returns about 1,000 rows per name
--     (the names sharing the common word) instead of 5,000, of which about 2
--     pass: 120 s.
--   The index removes the names that share no trigrams at all, but it cannot
--   help much with a word that a fifth of all names contain; it pays off most
--   when names are varied, as real place names mostly are.
--   The remaining cost is place_current (three LATERAL lookups per place),
--   evaluated for the places that are left after the name step.
--
-- Distance
--   haversine_km between the coordinates of each place's current address
--   (place_current: the address row known to be still in use, else the one
--   with the latest end). A place without any address has no coordinates;
--   haversine_km is STRICT and returns NULL, and the pair is not listed.
--
-- Thresholds (seeded data, :max_km 0.5)
--   0.35  18 pairs: the two true duplicates and 16 pairs of different
--         cinemas or bookshops sharing 'Sineması' or 'Kitabevi'
--   0.45  3 pairs: the true duplicates and Mehtap Sinemaları / Çınar Pasajı,
--         matched through its former name Çınar Sinemaları (0.458)
--   0.5   2 pairs: Gül Pastanesi / Gül Pastane (0.733, 48 m) and Karanfil
--         Kitabevi / Karanfil Kitap Evi (0.667, 75 m)
--   0.6   the same 2 pairs
--   0.5 finds both duplicates without noise and leaves more room for
--   misspellings than 0.6. Not listed at any threshold, as intended: Kervan
--   Kahvesi twice, 5.8 km apart; Kahve Durağı and Atölye 12 Kafe at the same
--   spot (similarity 0.08); Tunalı Kahve Evi / Tunalı Kafe (0.45, 130 m),
--   dismissed by a curator.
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
