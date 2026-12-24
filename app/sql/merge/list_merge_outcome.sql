-- feature: merge
-- category: DQL
-- description: What became of each name, address and type the source of a merge had: moved, demoted to alias, trimmed or dropped.
--
-- Parameters
--   :merge_id   the merge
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
