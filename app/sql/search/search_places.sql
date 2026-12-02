-- feature: search
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Public places matching optional name, type, neighbourhood and year filters, best name match first.
--
-- Parameters (each filter NULL = no filter)
--   :name              search text, matched against every name the place has had:
--                      primary names, former names and aliases. Pass NULL, not an
--                      empty string, when the search box is empty.
--   :place_type_id     the place has had this type (in :year, when a year is given)
--   :neighbourhood_id  the place has had an address in this neighbourhood
--                      (in :year, when a year is given)
--   :year              calendar year; only places confirmed or possibly active in it
--   :limit             maximum number of rows; NULL = no limit
--
-- Result: one row per public place (status 'active' and review_status 'approved')
--   place_id
--   name               current primary name (from place_current)
--   matched_name       the best-matching name when it is not the current name
--                      (a former name or an alias); NULL when the current name
--                      matched best, or without :name
--   similarity         word_similarity of :name to the best-matching name, 0 to 1,
--                      rounded to 3 decimals; NULL without :name
--   place_type_id, place_type                    current type
--   neighbourhood_id, district, neighbourhood    current address
--   certainty          'confirmed' or 'possible' in :year; NULL without :year
--   valid_period, start_earliest, start_latest, end_earliest, end_latest, is_ongoing
--                      the place's lifetime as stored (exact period or uncertain bounds)
--
-- Order: similarity descending when :name is given, then current name, then place_id.
--
-- Comparison key
--   Names are compared through search_key() on both sides: the search text and
--   each stored name are lowercased with the Turkish letters folded (İ, I, ı to
--   i; ç, ş, ğ, ü, ö, â, î, û to their plain letters). The database's lower()
--   alone does not pair I with ı or İ with i, and people often type names
--   without their marks. Through the key, 'KIZILAY' and 'kizilay' find
--   'Kızılay', 'isik' and 'IŞIK' find 'Işık', 'inci' finds 'İnci', 'cigdem'
--   finds 'Çiğdem' and 'buyuk sinema' finds 'Büyük Sinema'. The key is used only
--   for matching; the result shows the names as they are stored.
--
-- Name matching
--   A name row matches when either test holds (key = search_key(...)):
--     key(text) <% key(name)    word_similarity(key(text), key(name)) is at
--                               least the pg_trgm setting
--                               word_similarity_threshold (default 0.6, which
--                               the application never changes)
--     key(name) LIKE '%key(text)%'   plain substring; both keys are already
--                               lower case, so LIKE needs no ILIKE
--   word_similarity rather than similarity: the search text is usually a short
--   piece of a longer name. word_similarity compares the text with the best
--   matching stretch of the name, so 'sinema' scores 1 against 'Büyük Sinema';
--   similarity compares the two whole strings (0.54 here) and falls as the name
--   gets longer. Misspellings within that threshold are found: 'Büyk Sinema'
--   scores 0.67 against 'Büyük Sinema', 'ankra palas' 0.67 against 'Ankara Palas'.
--   The threshold is applied through the operator, not as an explicit
--   "word_similarity(...) >= 0.6", because only the operator form can be answered
--   by the trigram index; a function call in WHERE is evaluated row by row.
--   Backslash, % and _ in the search text are escaped so that the substring test
--   matches them literally instead of treating them as wildcards.
--
-- One row per place
--   matching_name lists every matching name row, possibly several per place.
--   DISTINCT ON (place_id) keeps the first row of each place in the ORDER BY of
--   matching_place: the highest score; on a tie the current name, so that
--   matched_name stays NULL when the current name matched as well as a former
--   one; then primary names before aliases; then the lowest place_name_id, so
--   that with two equally good former names matched_name never depends on the
--   physical order of rows.
--
-- Type and neighbourhood filters follow the history, not only the current values
--   A place passes the type filter when any of its type rows has that type; with
--   :year that row's possible_period must also overlap the year. The
--   neighbourhood filter works the same way on address rows. A search for
--   cinemas in 1985 therefore finds a cinema that is a shopping arcade today.
--   The type and neighbourhood shown in the result are the current ones.
--
-- Year filter
--   The year span is daterange(make_date(Y,1,1), make_date(Y+1,1,1)), end
--   exclusive. A place is kept when possible_period && span; certain_period
--   always lies inside possible_period, so this includes confirmed places.
--   certainty is 'confirmed' when certain_period && span, else 'possible'.
--   A place whose lifetime is unknown has an unbounded possible_period and an
--   empty certain_period, so it is 'possible' in every year.
--   When :year is NULL the span is NULL (not daterange(NULL, NULL), which would
--   be the unbounded range) and every year test is skipped.
--
-- Index
--   Benefits from the admin-managed index place_name_trgm
--   (idx_place_name_trgm, GIN (search_key(name) gin_trgm_ops) on place_name),
--   created with create_managed_index('place_name_trgm', admin_id). The index
--   is built on the same expression the query compares, search_key(name), and
--   both name tests, <% and LIKE, are operators of gin_trgm_ops. search_key is
--   a one-line SQL function, so the planner expands it in place on both sides;
--   EXPLAIN therefore shows lower(translate(name, ...)) instead of its name,
--   and the search text already folded ('Büyk' becomes 'buyk').
--   matching_name is a separate step over place_name, so the plan can start
--   from the names that match and look up only their places. EXPLAIN ANALYZE
--   on generated public places with two names each showed:
--   - Without the index: Seq Scan on place_name with the name test as a Filter;
--     "Rows Removed by Filter" is every name that did not match. The key is
--     computed for every name, so the name step took about 30 ms for 8,000
--     names and 490 ms for 40,000.
--   - With the index: Bitmap Heap Scan on place_name over a BitmapOr of two
--     Bitmap Index Scans on idx_place_name_trgm, with Index Cond
--     (lower(translate(name, ...)) %> 'text') and (... ~~ '%text%'). %> is the
--     same test as <% with the operands swapped, so that the indexed expression
--     stands on the left. A selective term took 0.1 ms on 8,000 names;
--     'sinema' (5% of the names) took 2 ms on 8,000 names and 33 ms instead of
--     490 ms on 40,000 (whole query 246 ms instead of 712 ms).
--   - Without :name the step is skipped (One-Time Filter: false) and the index
--     plays no part; the remaining cost is reading place_current for every
--     public place in order to sort by name.
WITH matching_name AS (
    SELECT pn.place_id,
           pn.place_name_id,
           pn.name,
           pn.is_primary,
           word_similarity(search_key(:name::text), search_key(pn.name)) AS score
    FROM place_name pn
    WHERE :name::text IS NOT NULL
      AND (   search_key(:name::text) <% search_key(pn.name)
           OR search_key(pn.name) LIKE '%'
                  || replace(replace(replace(search_key(:name::text), '\', '\\'), '%', '\%'), '_', '\_')
                  || '%')
),
search_year AS (
    SELECT CASE WHEN :year::int IS NOT NULL
                THEN daterange(make_date(:year::int, 1, 1), make_date(:year::int + 1, 1, 1))
           END AS span
),
matching_place AS (
    SELECT DISTINCT ON (p.place_id)
           p.place_id,
           pc.name,
           CASE WHEN mn.name IS DISTINCT FROM pc.name THEN mn.name END AS matched_name,
           mn.score,
           pc.place_type_id,
           pc.neighbourhood_id,
           CASE WHEN y.span IS NULL                THEN NULL
                WHEN p.certain_period && y.span    THEN 'confirmed'
                ELSE 'possible'
           END AS certainty,
           p.valid_period,
           p.start_earliest,
           p.start_latest,
           p.end_earliest,
           p.end_latest,
           p.is_ongoing
    FROM place p
    CROSS JOIN search_year y
    JOIN place_current pc ON pc.place_id = p.place_id
    LEFT JOIN matching_name mn ON mn.place_id = p.place_id
    WHERE p.status = 'active'
      AND p.review_status = 'approved'
      AND (:name::text IS NULL OR mn.place_id IS NOT NULL)
      AND (y.span IS NULL OR p.possible_period && y.span)
      AND (:place_type_id::bigint IS NULL OR EXISTS (
              SELECT 1
              FROM place_type_assignment pta
              WHERE pta.place_id = p.place_id
                AND pta.place_type_id = :place_type_id::bigint
                AND (y.span IS NULL OR pta.possible_period && y.span)))
      AND (:neighbourhood_id::bigint IS NULL OR EXISTS (
              SELECT 1
              FROM place_address pa
              WHERE pa.place_id = p.place_id
                AND pa.neighbourhood_id = :neighbourhood_id::bigint
                AND (y.span IS NULL OR pa.possible_period && y.span)))
    ORDER BY p.place_id,
             mn.score DESC,
             (mn.name = pc.name) DESC NULLS LAST,
             mn.is_primary DESC,
             mn.place_name_id
)
SELECT mp.place_id,
       mp.name,
       mp.matched_name,
       round(mp.score::numeric, 3) AS similarity,
       mp.place_type_id,
       pt.name                     AS place_type,
       mp.neighbourhood_id,
       nb.district,
       nb.name                     AS neighbourhood,
       mp.certainty,
       mp.valid_period,
       mp.start_earliest,
       mp.start_latest,
       mp.end_earliest,
       mp.end_latest,
       mp.is_ongoing
FROM matching_place mp
LEFT JOIN place_type pt    ON pt.place_type_id = mp.place_type_id
LEFT JOIN neighbourhood nb ON nb.neighbourhood_id = mp.neighbourhood_id
ORDER BY similarity DESC NULLS LAST,
         mp.name,
         mp.place_id
LIMIT :limit;
