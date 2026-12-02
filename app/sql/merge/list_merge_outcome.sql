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
--   outcome          what this merge did to the row:
--                    'moved'            the row exists after the merge,
--                                       unchanged (names: still primary if
--                                       it was; addresses and types: same
--                                       period)
--                    'demoted to alias' a primary name that is an alias after
--                                       the merge. merge_places demotes a
--                                       source primary name when the target
--                                       has a primary name whose certain
--                                       period overlaps its certain period,
--                                       and also a source primary name with
--                                       no certain period at all (period
--                                       unknown, or uncertain with an empty
--                                       core) whenever the target has a
--                                       primary name
--                    'trimmed'          an address or type whose period was
--                                       cut to what the target did not cover
--                    'dropped'          the row does not exist after the merge
--                                       (identical to one of the target's, an
--                                       uncertain row in conflict, or fully
--                                       covered by the target)
--   kept_period      for 'trimmed' rows, the period the row had after the
--                    merge; NULL otherwise
--   current_place_id the place the row belongs to today: the target, or a
--                    place the target was merged into later; NULL when no row
--                    with this id exists today
--
-- Order: names, addresses, types; within each like places/list_names
-- (earliest possible start first, unknown starts last, then the row id).
--
-- Approach
--   merge_places never changes a row's id: it moves rows by updating their
--   place_id, demotes a name by updating is_primary, trims an address or type
--   by updating valid_period, and drops a row by deleting it. So the fate of
--   each row can be read by comparing the snapshot taken before the merge with
--   the row of the same id after it. For each of the three arrays in
--   source_snapshot, jsonb_to_recordset turns the array back into typed rows
--   (dates and ranges are stored in their text form and read back as date and
--   daterange). The three parts are combined with UNION ALL and sorted in the
--   outer query.
--
-- Which rows count as "after the merge"
--   The target may itself have been merged into another place later (A into
--   B, then B into C). The rows of B today are then C's rows, changed by the
--   second merge as well: a name that A into B moved may have been dropped by
--   B into C, and a name may have been demoted by B into C. Comparing with
--   today's rows would report the second merge's work as the first one's.
--   The second merge's own snapshot holds B's rows exactly as they were just
--   before it, so it is the right "after" state for the first merge.
--   place_merge.source_place_id is unique (a place is merged at most once),
--   so the LEFT JOIN
--     place_merge nxt ON nxt.source_place_id = pm.target_place_id
--   finds at most one later merge of the target. It can only be later: the
--   target was active when this merge ran, and a merged place never becomes
--   active again.
--   The LATERAL subquery after_row then looks the row up by id in one of two
--   places, of which exactly one applies:
--     - in nxt.source_snapshot ('names', 'addresses' or 'types') when the
--       target was merged later;
--     - in the live table when it was not (nxt.merge_id IS NULL).
--   No row found means the merge dropped it. after_row returns the id as well,
--   so that "not found" can be told apart from a NULL column.
--   current_place_id answers a different question, where the row is today,
--   and is therefore always read from the live table (now_row).
--
-- Limits of this comparison
--   - An edit or deletion by a curator between this merge and the next merge
--     of the target (or today, if there was none) shows as this merge's
--     outcome.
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
           CASE WHEN after_row.row_id IS NULL                   THEN 'dropped'
                WHEN s.is_primary AND NOT after_row.is_primary  THEN 'demoted to alias'
                ELSE 'moved'
           END                   AS outcome,
           NULL::daterange       AS kept_period,
           now_row.place_id      AS current_place_id
    FROM place_merge AS pm
    LEFT JOIN place_merge AS nxt ON nxt.source_place_id = pm.target_place_id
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
    LEFT JOIN LATERAL (
        SELECT a.place_name_id AS row_id, a.is_primary
        FROM jsonb_to_recordset(nxt.source_snapshot -> 'names')
             AS a (place_name_id bigint, is_primary boolean)
        WHERE a.place_name_id = s.place_name_id
        UNION ALL
        SELECT pn.place_name_id, pn.is_primary
        FROM place_name AS pn
        WHERE nxt.merge_id IS NULL
          AND pn.place_name_id = s.place_name_id
    ) AS after_row ON true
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
           CASE WHEN after_row.row_id IS NULL                                 THEN 'dropped'
                WHEN after_row.valid_period IS DISTINCT FROM s.valid_period   THEN 'trimmed'
                ELSE 'moved'
           END,
           CASE WHEN after_row.valid_period IS DISTINCT FROM s.valid_period
                THEN after_row.valid_period
           END,
           now_row.place_id
    FROM place_merge AS pm
    LEFT JOIN place_merge AS nxt ON nxt.source_place_id = pm.target_place_id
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
    LEFT JOIN LATERAL (
        SELECT a.place_address_id AS row_id, a.valid_period
        FROM jsonb_to_recordset(nxt.source_snapshot -> 'addresses')
             AS a (place_address_id bigint, valid_period daterange)
        WHERE a.place_address_id = s.place_address_id
        UNION ALL
        SELECT pa.place_address_id, pa.valid_period
        FROM place_address AS pa
        WHERE nxt.merge_id IS NULL
          AND pa.place_address_id = s.place_address_id
    ) AS after_row ON true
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
           CASE WHEN after_row.row_id IS NULL                                 THEN 'dropped'
                WHEN after_row.valid_period IS DISTINCT FROM s.valid_period   THEN 'trimmed'
                ELSE 'moved'
           END,
           CASE WHEN after_row.valid_period IS DISTINCT FROM s.valid_period
                THEN after_row.valid_period
           END,
           now_row.place_id
    FROM place_merge AS pm
    LEFT JOIN place_merge AS nxt ON nxt.source_place_id = pm.target_place_id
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
    LEFT JOIN LATERAL (
        SELECT a.place_type_assignment_id AS row_id, a.valid_period
        FROM jsonb_to_recordset(nxt.source_snapshot -> 'types')
             AS a (place_type_assignment_id bigint, valid_period daterange)
        WHERE a.place_type_assignment_id = s.place_type_assignment_id
        UNION ALL
        SELECT pta.place_type_assignment_id, pta.valid_period
        FROM place_type_assignment AS pta
        WHERE nxt.merge_id IS NULL
          AND pta.place_type_assignment_id = s.place_type_assignment_id
    ) AS after_row ON true
    LEFT JOIN place_type_assignment AS now_row
           ON now_row.place_type_assignment_id = s.place_type_assignment_id
    WHERE pm.merge_id = :merge_id
) AS o
ORDER BY CASE o.kind WHEN 'name' THEN 1 WHEN 'address' THEN 2 ELSE 3 END,
         coalesce(lower(o.valid_period), o.start_earliest) NULLS LAST,
         o.start_latest NULLS LAST,
         o.row_id;
