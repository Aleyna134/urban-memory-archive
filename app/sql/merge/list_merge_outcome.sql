-- feature: merge
-- owner: Both
-- category: DQL
-- author: agent
-- description: What became of each name, address and type the source of a merge had: moved, demoted to alias, trimmed or dropped.
--
-- Parameters
--   :merge_id   the merge
--
-- Result: one row per name, address and type row in the source's snapshot;
-- no rows when the merge does not exist
--   kind             'name', 'address' or 'type'
--   row_id           place_name_id, place_address_id or
--                    place_type_assignment_id of the row
--   label            the name; the address as "address text, neighbourhood,
--                    district" (address text left out when there was none);
--                    the type's name
--   is_primary       for names, whether it was a primary name before the
--                    merge; NULL for addresses and types
--   valid_period, start_earliest, start_latest, end_earliest, end_latest,
--   is_ongoing       the row's period before the merge, as stored, so the
--                    page shows it with the same period filter as everywhere
--                    else
--   outcome          'moved'            a row with this id exists and is
--                                       unchanged (names: still primary if
--                                       it was; addresses and types: same
--                                       period)
--                    'demoted to alias' a primary name that is now an alias,
--                                       because the target had a primary
--                                       name certain at the same time
--                    'trimmed'          an address or type whose period was
--                                       cut to what the target did not cover
--                    'dropped'          no row with this id exists any more
--                                       (identical to one of the target's, an
--                                       uncertain row in conflict, or fully
--                                       covered by the target)
--   kept_period      for 'trimmed' rows, the period the row has now; NULL
--                    otherwise
--   current_place_id the place the row belongs to now: the target, or the
--                    place the target was merged into later; NULL when dropped
--
-- Order: names, addresses, types; within each like places/list_names
-- (earliest possible start first, unknown starts last, then the row id).
--
-- Approach
--   merge_places never changes a row's id: it moves rows by updating their
--   place_id, demotes a name by updating is_primary, trims an address or type
--   by updating valid_period, and drops a row by deleting it. So the fate of
--   each row can be read by comparing the snapshot with the row of the same id
--   today. For each of the three arrays in source_snapshot, jsonb_to_recordset
--   turns the array back into typed rows (dates and ranges are stored in their
--   text form and read back as date and daterange), and a LEFT JOIN on the id
--   finds the row today; a missing row means it was dropped. The three parts
--   are combined with UNION ALL and sorted in the outer query.
--
-- Limits of this comparison
--   - It compares with today's rows. If a curator later edited or deleted a
--     moved row, this shows that edit as the merge's outcome.
--   - A target row lying inside the source row's period splits the source row
--     in two. The first piece keeps the id and is reported as 'trimmed' with
--     that piece as kept_period; the second piece is a new row on the target.
--     Nothing ties the new row to the snapshot, so it is not listed here; it
--     appears among the target's addresses or types.
--   - Only names, addresses and types are listed. Submission and collection
--     links, dismissals and subtype details are in the snapshot itself
--     (merge/get_merge).
SELECT o.kind,
       o.row_id,
       o.label,
       o.is_primary,
       o.valid_period,
       o.start_earliest,
       o.start_latest,
       o.end_earliest,
       o.end_latest,
       o.is_ongoing,
       o.outcome,
       o.kept_period,
       o.current_place_id
FROM (
    SELECT 'name'                AS kind,
           s.place_name_id       AS row_id,
           s.name                AS label,
           s.is_primary,
           s.valid_period,
           s.start_earliest,
           s.start_latest,
           s.end_earliest,
           s.end_latest,
           s.is_ongoing,
           CASE WHEN now_row.place_name_id IS NULL             THEN 'dropped'
                WHEN s.is_primary AND NOT now_row.is_primary   THEN 'demoted to alias'
                ELSE 'moved'
           END                   AS outcome,
           NULL::daterange       AS kept_period,
           now_row.place_id      AS current_place_id
    FROM place_merge AS pm
    CROSS JOIN jsonb_to_recordset(pm.source_snapshot -> 'names')
         AS s (place_name_id bigint,
               name text,
               is_primary boolean,
               valid_period daterange,
               start_earliest date,
               start_latest date,
               end_earliest date,
               end_latest date,
               is_ongoing boolean)
    LEFT JOIN place_name AS now_row ON now_row.place_name_id = s.place_name_id
    WHERE pm.merge_id = :merge_id

    UNION ALL

    SELECT 'address',
           s.place_address_id,
           concat_ws(', ', s.address_text, nb.name, nb.district),
           NULL::boolean,
           s.valid_period,
           s.start_earliest,
           s.start_latest,
           s.end_earliest,
           s.end_latest,
           s.is_ongoing,
           CASE WHEN now_row.place_address_id IS NULL                       THEN 'dropped'
                WHEN now_row.valid_period IS DISTINCT FROM s.valid_period   THEN 'trimmed'
                ELSE 'moved'
           END,
           CASE WHEN now_row.valid_period IS DISTINCT FROM s.valid_period
                THEN now_row.valid_period
           END,
           now_row.place_id
    FROM place_merge AS pm
    CROSS JOIN jsonb_to_recordset(pm.source_snapshot -> 'addresses')
         AS s (place_address_id bigint,
               address_text text,
               neighbourhood_id bigint,
               valid_period daterange,
               start_earliest date,
               start_latest date,
               end_earliest date,
               end_latest date,
               is_ongoing boolean)
    LEFT JOIN neighbourhood AS nb ON nb.neighbourhood_id = s.neighbourhood_id
    LEFT JOIN place_address AS now_row ON now_row.place_address_id = s.place_address_id
    WHERE pm.merge_id = :merge_id

    UNION ALL

    SELECT 'type',
           s.place_type_assignment_id,
           pt.name,
           NULL::boolean,
           s.valid_period,
           s.start_earliest,
           s.start_latest,
           s.end_earliest,
           s.end_latest,
           s.is_ongoing,
           CASE WHEN now_row.place_type_assignment_id IS NULL               THEN 'dropped'
                WHEN now_row.valid_period IS DISTINCT FROM s.valid_period   THEN 'trimmed'
                ELSE 'moved'
           END,
           CASE WHEN now_row.valid_period IS DISTINCT FROM s.valid_period
                THEN now_row.valid_period
           END,
           now_row.place_id
    FROM place_merge AS pm
    CROSS JOIN jsonb_to_recordset(pm.source_snapshot -> 'types')
         AS s (place_type_assignment_id bigint,
               place_type_id bigint,
               valid_period daterange,
               start_earliest date,
               start_latest date,
               end_earliest date,
               end_latest date,
               is_ongoing boolean)
    LEFT JOIN place_type AS pt ON pt.place_type_id = s.place_type_id
    LEFT JOIN place_type_assignment AS now_row
           ON now_row.place_type_assignment_id = s.place_type_assignment_id
    WHERE pm.merge_id = :merge_id
) AS o
ORDER BY CASE o.kind WHEN 'name' THEN 1 WHEN 'address' THEN 2 ELSE 3 END,
         coalesce(lower(o.valid_period), o.start_earliest) NULLS LAST,
         o.start_latest NULLS LAST,
         o.row_id;
