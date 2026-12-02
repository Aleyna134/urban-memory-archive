-- feature: timeline
-- owner: Yildiz
-- category: DQL
-- author: agent
-- description: Every name, address and type row of a place plus its lifetime, as one ordered event list.
--
-- Parameters
--   :place_id   the place; any status and any review status (the route
--               decides what may be shown)
--
-- Result: one row for the lifetime and one per history row; no rows when the
-- id does not exist
--   kind           'lifetime' | 'name' | 'address' | 'type'
--   row_id         id of the history row (place_name_id, place_address_id or
--                  place_type_assignment_id); NULL for the lifetime row
--   label          lifetime: the fixed text 'Lifetime of the place'
--                  name:     the name
--                  address:  address text, neighbourhood, district, joined
--                            with ', ' (concat_ws skips a missing address text)
--                  type:     the type's display name
--   detail         'alias' for a name that is not primary, otherwise NULL
--   latitude, longitude
--                  coordinates of an address row, NULL for the other kinds
--   is_exact       true when the row is stored as an exact period
--                  (valid_period IS NOT NULL), false when it has uncertain bounds
--   period_start   lower(possible_period): the earliest day the fact may have
--                  started; NULL when the start is unknown
--   period_end     upper(possible_period): the day after the last day it may
--                  have held (daterange upper bounds are exclusive); NULL when
--                  the end is open or unknown
--   valid_period, start_earliest, start_latest, end_earliest, end_latest,
--   is_ongoing     the six period columns as stored, so the page can describe
--                  an uncertain period in words
--
-- One list from four tables
--   The lifetime lives on place, the history in three tables. UNION ALL stacks
--   them; each branch returns the same columns, so a column that does not apply
--   to a kind is NULL there (typed in the first branch, which fixes the column
--   types of the whole union). UNION ALL rather than UNION: the rows are
--   different facts and must not be collapsed or compared for duplicates.
--   A merged place keeps only its lifetime row: its history rows were moved to
--   the place it was merged into.
--
-- Order (ORDER BY on the wrapping query, because ORDER BY directly after a
-- UNION may only name output columns, not expressions)
--   1. lower(possible_period), earliest possible start first. possible_period
--      is the generated column: the exact period, or [start_earliest,
--      end_latest). Its lower bound is NULL when the earliest start is unknown,
--      and NULLS LAST puts those rows at the end. A lifetime that is entirely
--      unknown is therefore last as well.
--   2. The latest possible start: the exact start, or start_latest. Among rows
--      with the same earliest start (or none), the one that must have started
--      sooner comes first: "in use by 1950" before "in use by 1990", and both
--      before a row whose start is completely unknown.
--   3. A fixed kind order (lifetime, name, address, type), then row_id: rows
--      that start alike always come out in the same order, the row entered
--      first first.
--
-- Each branch reads the rows of one place. place has its primary key and each
-- history table an index on place_id, so the cost does not grow with the size
-- of the archive. On the demo data (about sixty places) EXPLAIN shows
-- sequential scans of the small tables and a bitmap scan on
-- place_type_assignment_place_idx: at that size the planner may read a whole
-- table rather than go through an index.
WITH event AS (
    SELECT 'lifetime'::text              AS kind,
           NULL::bigint                  AS row_id,
           'Lifetime of the place'::text AS label,
           NULL::text                    AS detail,
           NULL::double precision        AS latitude,
           NULL::double precision        AS longitude,
           p.valid_period,
           p.start_earliest,
           p.start_latest,
           p.end_earliest,
           p.end_latest,
           p.is_ongoing,
           p.possible_period
    FROM place AS p
    WHERE p.place_id = :place_id

    UNION ALL

    SELECT 'name',
           pn.place_name_id,
           pn.name,
           CASE WHEN NOT pn.is_primary THEN 'alias' END,
           NULL,
           NULL,
           pn.valid_period,
           pn.start_earliest,
           pn.start_latest,
           pn.end_earliest,
           pn.end_latest,
           pn.is_ongoing,
           pn.possible_period
    FROM place_name AS pn
    WHERE pn.place_id = :place_id

    UNION ALL

    SELECT 'address',
           pa.place_address_id,
           concat_ws(', ', pa.address_text, nb.name, nb.district),
           NULL,
           pa.latitude,
           pa.longitude,
           pa.valid_period,
           pa.start_earliest,
           pa.start_latest,
           pa.end_earliest,
           pa.end_latest,
           pa.is_ongoing,
           pa.possible_period
    FROM place_address AS pa
    JOIN neighbourhood AS nb ON nb.neighbourhood_id = pa.neighbourhood_id
    WHERE pa.place_id = :place_id

    UNION ALL

    SELECT 'type',
           pta.place_type_assignment_id,
           pt.name,
           NULL,
           NULL,
           NULL,
           pta.valid_period,
           pta.start_earliest,
           pta.start_latest,
           pta.end_earliest,
           pta.end_latest,
           pta.is_ongoing,
           pta.possible_period
    FROM place_type_assignment AS pta
    JOIN place_type AS pt ON pt.place_type_id = pta.place_type_id
    WHERE pta.place_id = :place_id
)
SELECT e.kind,
       e.row_id,
       e.label,
       e.detail,
       e.latitude,
       e.longitude,
       e.valid_period IS NOT NULL AS is_exact,
       lower(e.possible_period)   AS period_start,
       upper(e.possible_period)   AS period_end,
       e.valid_period,
       e.start_earliest,
       e.start_latest,
       e.end_earliest,
       e.end_latest,
       e.is_ongoing
FROM event AS e
ORDER BY lower(e.possible_period) NULLS LAST,
         coalesce(lower(e.valid_period), e.start_latest) NULLS LAST,
         CASE e.kind WHEN 'lifetime' THEN 1
                     WHEN 'name'     THEN 2
                     WHEN 'address'  THEN 3
                     ELSE 4
         END,
         e.row_id;
