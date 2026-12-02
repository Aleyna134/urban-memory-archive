-- 004_admin_ddl.sql — runtime DDL behind whitelists
--
-- Rule for this whole file: every identifier or definition that reaches EXECUTE
-- comes from a catalog table seeded by a migration, never from request input.
-- The application passes only ids/codes. The application must never INSERT or
-- UPDATE the catalog tables (detail_field_catalog, managed_index, report_view).

-- ---------------------------------------------------------------------------
-- Subtype detail fields
-- ---------------------------------------------------------------------------
CREATE TABLE detail_field_catalog (
    field_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    column_name text NOT NULL UNIQUE CHECK (column_name ~ '^[a-z][a-z0-9_]{1,40}$'),
    data_type   text NOT NULL CHECK (data_type IN ('integer', 'numeric', 'text', 'boolean', 'date')),
    label       text NOT NULL
);

INSERT INTO detail_field_catalog (column_name, data_type, label) VALUES
    ('screen_count',    'integer', 'Number of screens'),
    ('seat_capacity',   'integer', 'Seat capacity'),
    ('has_stage',       'boolean', 'Has a stage'),
    ('machine_count',   'integer', 'Number of game machines'),
    ('specialty',       'text',    'Speciality'),
    ('sold_secondhand', 'boolean', 'Sold second-hand items'),
    ('floor_count',     'integer', 'Number of floors'),
    ('founded_by',      'text',    'Founder');

CREATE TABLE place_type_detail_field (
    place_type_id bigint NOT NULL REFERENCES place_type (place_type_id),
    field_id      bigint NOT NULL REFERENCES detail_field_catalog (field_id),
    added_by      bigint REFERENCES app_user (user_id),
    added_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (place_type_id, field_id)
);

-- Adds a catalog field as a real column on the type's detail table, creating
-- the table (place_detail_<type code>) on first use.
CREATE FUNCTION add_detail_field(p_type_id bigint, p_field_id bigint, p_actor bigint)
RETURNS name
LANGUAGE plpgsql AS $$
DECLARE
    v_code  text;
    v_tbl   name;
    v_col   text;
    v_dtype text;
    v_active boolean;
BEGIN
    PERFORM assert_role(p_actor, 'admin');

    SELECT code, detail_table, is_active INTO v_code, v_tbl, v_active
    FROM place_type WHERE place_type_id = p_type_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'place type % does not exist', p_type_id USING ERRCODE = 'foreign_key_violation';
    END IF;
    IF NOT v_active THEN
        RAISE EXCEPTION 'place type "%" is deactivated; fields cannot be added to it', v_code
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT column_name, data_type INTO v_col, v_dtype
    FROM detail_field_catalog WHERE field_id = p_field_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'field % is not in the catalog', p_field_id USING ERRCODE = 'foreign_key_violation';
    END IF;

    IF EXISTS (SELECT 1 FROM place_type_detail_field
               WHERE place_type_id = p_type_id AND field_id = p_field_id) THEN
        RAISE EXCEPTION 'field "%" is already defined for type "%"', v_col, v_code
            USING ERRCODE = 'unique_violation';
    END IF;

    IF v_tbl IS NULL THEN
        v_tbl := 'place_detail_' || v_code;
        EXECUTE format(
            'CREATE TABLE %I (place_id bigint PRIMARY KEY REFERENCES place (place_id) ON DELETE CASCADE)',
            v_tbl);
        -- detail rows follow the same rule as every other table with a place_id
        EXECUTE format(
            'CREATE TRIGGER reject_merged BEFORE INSERT OR UPDATE ON %I
             FOR EACH ROW EXECUTE FUNCTION trg_reject_merged_place()', v_tbl);
        UPDATE place_type SET detail_table = v_tbl WHERE place_type_id = p_type_id;
    END IF;

    -- v_dtype is one of five literals enforced by the catalog CHECK; map it again
    -- here so the type keyword placed in the DDL is a literal from this function.
    EXECUTE format('ALTER TABLE %I ADD COLUMN %I %s', v_tbl, v_col,
        CASE v_dtype WHEN 'integer' THEN 'integer' WHEN 'numeric' THEN 'numeric'
                     WHEN 'text'    THEN 'text'    WHEN 'boolean' THEN 'boolean'
                     WHEN 'date'    THEN 'date' END);

    INSERT INTO place_type_detail_field (place_type_id, field_id, added_by)
    VALUES (p_type_id, p_field_id, p_actor);

    INSERT INTO moderation_log (actor_id, action, target_kind, target_id, note)
    VALUES (p_actor, 'detail_field_added', 'place_type', p_type_id,
            format('%s.%s (%s)', v_tbl, v_col, v_dtype));
    RETURN v_tbl;
END;
$$;

-- Writes one detail value for a place. p_value is text and is cast to the
-- field's type by PostgreSQL (a bad value raises invalid_text_representation).
-- The place must be active and must have, or have had, the type: a cinema that
-- became an arcade still has a screen count.
CREATE FUNCTION set_place_detail(p_place_id bigint, p_type_id bigint, p_field_id bigint, p_value text)
RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_tbl   name;
    v_col   text;
    v_dtype text;
BEGIN
    SELECT pt.detail_table, c.column_name, c.data_type INTO v_tbl, v_col, v_dtype
    FROM place_type_detail_field f
    JOIN place_type pt           ON pt.place_type_id = f.place_type_id
    JOIN detail_field_catalog c  ON c.field_id = f.field_id
    WHERE f.place_type_id = p_type_id AND f.field_id = p_field_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'field % is not defined for type %', p_field_id, p_type_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    IF (SELECT status FROM place WHERE place_id = p_place_id FOR KEY SHARE)
       IS DISTINCT FROM 'active' THEN
        RAISE EXCEPTION 'place % does not exist or has been merged', p_place_id
            USING ERRCODE = 'check_violation';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM place_type_assignment
                   WHERE place_id = p_place_id AND place_type_id = p_type_id) THEN
        RAISE EXCEPTION 'place % has never had type %, so it has no such details',
            p_place_id, p_type_id USING ERRCODE = 'check_violation';
    END IF;

    EXECUTE format(
        'INSERT INTO %1$I (place_id, %2$I) VALUES ($1, $2::%3$s)
         ON CONFLICT (place_id) DO UPDATE SET %2$I = EXCLUDED.%2$I',
        v_tbl, v_col,
        CASE v_dtype WHEN 'integer' THEN 'integer' WHEN 'numeric' THEN 'numeric'
                     WHEN 'text'    THEN 'text'    WHEN 'boolean' THEN 'boolean'
                     WHEN 'date'    THEN 'date' END)
        USING p_place_id, p_value;
END;
$$;

-- All detail values of a place for one type, as {"column": value, ...}.
CREATE FUNCTION get_place_details(p_place_id bigint, p_type_id bigint)
RETURNS jsonb
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_tbl    name;
    v_result jsonb;
BEGIN
    SELECT detail_table INTO v_tbl FROM place_type WHERE place_type_id = p_type_id;
    IF v_tbl IS NULL THEN
        RETURN '{}'::jsonb;
    END IF;
    EXECUTE format('SELECT to_jsonb(d) - ''place_id'' FROM %I d WHERE d.place_id = $1', v_tbl)
        INTO v_result USING p_place_id;
    RETURN coalesce(v_result, '{}'::jsonb);
END;
$$;

-- ---------------------------------------------------------------------------
-- Moderation log partitions
-- ---------------------------------------------------------------------------
CREATE TABLE moderation_log_archive (
    log_year    int PRIMARY KEY,
    table_name  name NOT NULL UNIQUE,
    detached_by bigint REFERENCES app_user (user_id),
    detached_at timestamptz NOT NULL DEFAULT now()
);

-- What exists right now: attached partitions and detached archives.
CREATE VIEW moderation_log_partition AS
SELECT substring(c.relname FROM '\d{4}$')::int AS log_year,
       c.relname                               AS table_name,
       'attached'::text                        AS state,
       NULL::timestamptz                       AS detached_at
FROM pg_inherits i
JOIN pg_class c ON c.oid = i.inhrelid
WHERE i.inhparent = 'moderation_log'::regclass
UNION ALL
SELECT log_year, table_name, 'archived', detached_at
FROM moderation_log_archive;

CREATE FUNCTION create_moderation_log_partition(p_year int, p_actor bigint)
RETURNS name
LANGUAGE plpgsql AS $$
DECLARE
    v_tbl name := 'moderation_log_' || p_year;
BEGIN
    PERFORM assert_role(p_actor, 'admin');
    IF p_year IS NULL OR p_year NOT BETWEEN 2000 AND 2100 THEN
        RAISE EXCEPTION 'year % is out of range', p_year USING ERRCODE = 'check_violation';
    END IF;
    IF EXISTS (SELECT 1 FROM moderation_log_partition WHERE log_year = p_year) THEN
        RAISE EXCEPTION 'a partition or archive for % already exists', p_year
            USING ERRCODE = 'duplicate_table';
    END IF;

    EXECUTE format(
        'CREATE TABLE %I PARTITION OF moderation_log FOR VALUES FROM (%L) TO (%L)',
        v_tbl,
        make_timestamptz(p_year,     1, 1, 0, 0, 0, 'Europe/Istanbul'),
        make_timestamptz(p_year + 1, 1, 1, 0, 0, 0, 'Europe/Istanbul'));

    INSERT INTO moderation_log (actor_id, action, target_kind, note)
    VALUES (p_actor, 'partition_created', 'system', v_tbl);
    RETURN v_tbl;
END;
$$;

-- Detaches a year and keeps it as a standalone, still-readable archive table.
CREATE FUNCTION detach_moderation_log_partition(p_year int, p_actor bigint)
RETURNS name
LANGUAGE plpgsql AS $$
DECLARE
    v_tbl     name := 'moderation_log_' || p_year;
    v_archive name := 'moderation_log_archive_' || p_year;
BEGIN
    PERFORM assert_role(p_actor, 'admin');
    IF NOT EXISTS (SELECT 1 FROM moderation_log_partition
                   WHERE log_year = p_year AND state = 'attached') THEN
        RAISE EXCEPTION 'there is no attached partition for %', p_year
            USING ERRCODE = 'undefined_table';
    END IF;
    IF p_year >= extract(year FROM now() AT TIME ZONE 'Europe/Istanbul')::int THEN
        RAISE EXCEPTION 'only past years can be archived (% is current or future)', p_year
            USING ERRCODE = 'check_violation';
    END IF;

    EXECUTE format('ALTER TABLE moderation_log DETACH PARTITION %I', v_tbl);
    EXECUTE format('ALTER TABLE %I RENAME TO %I', v_tbl, v_archive);

    INSERT INTO moderation_log_archive (log_year, table_name, detached_by)
    VALUES (p_year, v_archive, p_actor);
    INSERT INTO moderation_log (actor_id, action, target_kind, note)
    VALUES (p_actor, 'partition_detached', 'system', v_archive);
    RETURN v_archive;
END;
$$;

-- Reads an archived year. The table name comes from moderation_log_archive.
CREATE FUNCTION read_moderation_log_archive(p_year int)
RETURNS SETOF moderation_log
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_tbl name;
BEGIN
    SELECT table_name INTO v_tbl FROM moderation_log_archive WHERE log_year = p_year;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'no archive exists for %', p_year USING ERRCODE = 'undefined_table';
    END IF;
    RETURN QUERY EXECUTE format('SELECT * FROM %I ORDER BY logged_at, log_id', v_tbl);
END;
$$;

-- ---------------------------------------------------------------------------
-- Admin-managed indexes
-- ---------------------------------------------------------------------------
CREATE TABLE managed_index (
    index_code  text PRIMARY KEY CHECK (index_code ~ '^[a-z][a-z0-9_]{1,40}$'),
    index_name  name NOT NULL UNIQUE,
    table_name  name NOT NULL,
    definition  text NOT NULL,     -- complete CREATE INDEX statement, migration-seeded only
    description text NOT NULL
);

INSERT INTO managed_index (index_code, index_name, table_name, definition, description) VALUES
    ('place_name_trgm', 'idx_place_name_trgm', 'place_name',
     'CREATE INDEX idx_place_name_trgm ON place_name USING gin (search_key(name) gin_trgm_ops)',
     'Trigram index for name search and duplicate detection'),
    ('place_address_neighbourhood', 'idx_place_address_neighbourhood', 'place_address',
     'CREATE INDEX idx_place_address_neighbourhood ON place_address (neighbourhood_id)',
     'Neighbourhood filter in search and reports'),
    ('place_possible_period', 'idx_place_possible_period', 'place',
     'CREATE INDEX idx_place_possible_period ON place USING gist (possible_period)',
     'Year filter for the map view'),
    ('submission_status', 'idx_submission_status', 'submission',
     'CREATE INDEX idx_submission_status ON submission (status, submitted_at)',
     'Moderation queue ordering');

CREATE VIEW managed_index_status AS
SELECT m.index_code, m.index_name, m.table_name, m.description,
       (i.indexname IS NOT NULL) AS is_created
FROM managed_index m
LEFT JOIN pg_indexes i
       ON i.schemaname = current_schema() AND i.indexname = m.index_name;

CREATE FUNCTION create_managed_index(p_code text, p_actor bigint)
RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_def text;
BEGIN
    PERFORM assert_role(p_actor, 'admin');
    SELECT definition INTO v_def FROM managed_index WHERE index_code = p_code;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'unknown index code "%"', p_code USING ERRCODE = 'undefined_object';
    END IF;
    IF (SELECT is_created FROM managed_index_status WHERE index_code = p_code) THEN
        RAISE EXCEPTION 'index "%" already exists', p_code USING ERRCODE = 'duplicate_object';
    END IF;
    EXECUTE v_def;
    INSERT INTO moderation_log (actor_id, action, target_kind, note)
    VALUES (p_actor, 'index_created', 'system', p_code);
END;
$$;

CREATE FUNCTION drop_managed_index(p_code text, p_actor bigint)
RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_name name;
BEGIN
    PERFORM assert_role(p_actor, 'admin');
    SELECT index_name INTO v_name FROM managed_index WHERE index_code = p_code;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'unknown index code "%"', p_code USING ERRCODE = 'undefined_object';
    END IF;
    IF NOT (SELECT is_created FROM managed_index_status WHERE index_code = p_code) THEN
        RAISE EXCEPTION 'index "%" does not exist, so it cannot be dropped', p_code
            USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    EXECUTE format('DROP INDEX %I', v_name);
    INSERT INTO moderation_log (actor_id, action, target_kind, note)
    VALUES (p_actor, 'index_dropped', 'system', p_code);
END;
$$;

-- ---------------------------------------------------------------------------
-- Predefined report views (materialized), published/refreshed by an admin
-- ---------------------------------------------------------------------------
CREATE TABLE report_view (
    view_code         text PRIMARY KEY CHECK (view_code ~ '^[a-z][a-z0-9_]{1,40}$'),
    view_name         name NOT NULL UNIQUE,
    title             text NOT NULL,
    definition        text NOT NULL,   -- a SELECT statement, migration-seeded only
    last_refreshed_at timestamptz
);

-- closed_cinemas: one row per period in which a public place was a cinema and
-- that has ended, either because the type changed or because the place closed.
-- The name and the neighbourhood are the ones the place had during the cinema
-- period (the latest of them when there were several), falling back to the
-- current ones when no name or address row covers that period.
--
-- type_trend: for each of the last 20 years, neighbourhood and type, how many
-- public places were there. A place counts under every type and neighbourhood
-- its history gives it in that year (a cinema that became an arcade in 2010 is
-- both in 2010). It is confirmed when its lifetime, type and address are all
-- certain in that year and possible otherwise; each place is counted once per
-- cell, in one of the two columns.
INSERT INTO report_view (view_code, view_name, title, definition) VALUES
('closed_cinemas', 'mv_closed_cinemas', 'Ankara''s closed cinemas', $def$
    SELECT p.place_id,
           coalesce(nm.name, pc.name)  AS name,
           nb.district,
           nb.name                     AS neighbourhood,
           lower(a.possible_period)    AS cinema_from,
           least(upper(a.possible_period), upper(p.possible_period)) AS cinema_until
    FROM place_type_assignment a
    JOIN place_type pt         ON pt.place_type_id = a.place_type_id AND pt.code = 'cinema'
    JOIN place p               ON p.place_id = a.place_id
    JOIN place_current pc      ON pc.place_id = p.place_id
    LEFT JOIN LATERAL (
        SELECT pn.name
        FROM place_name pn
        WHERE pn.place_id = p.place_id AND pn.is_primary
          AND pn.possible_period && a.possible_period
        ORDER BY upper(pn.possible_period) DESC NULLS FIRST, pn.place_name_id DESC
        LIMIT 1
    ) nm ON true
    LEFT JOIN LATERAL (
        SELECT pa.neighbourhood_id
        FROM place_address pa
        WHERE pa.place_id = p.place_id
          AND pa.possible_period && a.possible_period
        ORDER BY upper(pa.possible_period) DESC NULLS FIRST, pa.place_address_id DESC
        LIMIT 1
    ) ad ON true
    LEFT JOIN neighbourhood nb
           ON nb.neighbourhood_id = coalesce(ad.neighbourhood_id, pc.neighbourhood_id)
    WHERE p.status = 'active'
      AND p.review_status = 'approved'
      AND (NOT upper_inf(a.possible_period) OR NOT upper_inf(p.possible_period))
    ORDER BY 2, 1, 5
$def$),
('type_trend', 'mv_type_trend', 'Place types per neighbourhood, last 20 years', $def$
    SELECT nb.neighbourhood_id,
           nb.district,
           nb.name AS neighbourhood,
           pt.place_type_id,
           pt.name AS place_type,
           c.year,
           count(*) FILTER (WHERE c.is_confirmed)      AS confirmed_count,
           count(*) FILTER (WHERE NOT c.is_confirmed)  AS possible_count
    FROM (
        SELECT y.year, pa.neighbourhood_id, ta.place_type_id, p.place_id,
               bool_or(    p.certain_period  && y.span
                       AND ta.certain_period && y.span
                       AND pa.certain_period && y.span) AS is_confirmed
        FROM generate_series(
                 extract(year FROM now() AT TIME ZONE 'Europe/Istanbul')::int - 19,
                 extract(year FROM now() AT TIME ZONE 'Europe/Istanbul')::int) AS g (year)
        CROSS JOIN LATERAL (SELECT g.year,
                                   daterange(make_date(g.year, 1, 1),
                                             make_date(g.year + 1, 1, 1)) AS span) y
        JOIN place p                  ON p.possible_period && y.span
        JOIN place_type_assignment ta ON ta.place_id = p.place_id AND ta.possible_period && y.span
        JOIN place_address pa         ON pa.place_id = p.place_id AND pa.possible_period && y.span
        WHERE p.status = 'active' AND p.review_status = 'approved'
        GROUP BY y.year, pa.neighbourhood_id, ta.place_type_id, p.place_id
    ) c
    JOIN neighbourhood nb ON nb.neighbourhood_id = c.neighbourhood_id
    JOIN place_type pt    ON pt.place_type_id = c.place_type_id
    GROUP BY nb.neighbourhood_id, nb.district, nb.name, pt.place_type_id, pt.name, c.year
    ORDER BY nb.district, nb.name, pt.name, c.year
$def$);

CREATE VIEW report_view_status AS
SELECT r.view_code, r.view_name, r.title, r.last_refreshed_at,
       (m.matviewname IS NOT NULL) AS is_published
FROM report_view r
LEFT JOIN pg_matviews m
       ON m.schemaname = current_schema() AND m.matviewname = r.view_name;

CREATE FUNCTION publish_report_view(p_code text, p_actor bigint)
RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_name name;
    v_def  text;
BEGIN
    PERFORM assert_role(p_actor, 'admin');
    SELECT view_name, definition INTO v_name, v_def FROM report_view WHERE view_code = p_code;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'unknown report view "%"', p_code USING ERRCODE = 'undefined_object';
    END IF;
    IF (SELECT is_published FROM report_view_status WHERE view_code = p_code) THEN
        RAISE EXCEPTION 'report view "%" is already published', p_code USING ERRCODE = 'duplicate_object';
    END IF;
    EXECUTE format('CREATE MATERIALIZED VIEW %I AS %s', v_name, v_def);
    UPDATE report_view SET last_refreshed_at = now() WHERE view_code = p_code;
    INSERT INTO moderation_log (actor_id, action, target_kind, note)
    VALUES (p_actor, 'report_view_published', 'system', p_code);
END;
$$;

CREATE FUNCTION refresh_report_view(p_code text, p_actor bigint)
RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_name name;
BEGIN
    PERFORM assert_role(p_actor, 'admin');
    SELECT view_name INTO v_name FROM report_view WHERE view_code = p_code;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'unknown report view "%"', p_code USING ERRCODE = 'undefined_object';
    END IF;
    IF NOT (SELECT is_published FROM report_view_status WHERE view_code = p_code) THEN
        RAISE EXCEPTION 'report view "%" is not published, so it cannot be refreshed', p_code
            USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    EXECUTE format('REFRESH MATERIALIZED VIEW %I', v_name);
    UPDATE report_view SET last_refreshed_at = now() WHERE view_code = p_code;
    INSERT INTO moderation_log (actor_id, action, target_kind, note)
    VALUES (p_actor, 'report_view_refreshed', 'system', p_code);
END;
$$;

CREATE FUNCTION drop_report_view(p_code text, p_actor bigint)
RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_name name;
BEGIN
    PERFORM assert_role(p_actor, 'admin');
    SELECT view_name INTO v_name FROM report_view WHERE view_code = p_code;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'unknown report view "%"', p_code USING ERRCODE = 'undefined_object';
    END IF;
    IF NOT (SELECT is_published FROM report_view_status WHERE view_code = p_code) THEN
        RAISE EXCEPTION 'report view "%" is not published, so it cannot be dropped', p_code
            USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    EXECUTE format('DROP MATERIALIZED VIEW %I', v_name);
    UPDATE report_view SET last_refreshed_at = NULL WHERE view_code = p_code;
    INSERT INTO moderation_log (actor_id, action, target_kind, note)
    VALUES (p_actor, 'report_view_dropped', 'system', p_code);
END;
$$;

-- Rows of a published report view as JSON objects (columns differ per view).
-- json, not jsonb: json keeps the view's column order, so a page can render the
-- rows as a table without knowing the columns. Row order is the order the view
-- was built in; each definition ends with its own ORDER BY.
CREATE FUNCTION read_report_view(p_code text)
RETURNS SETOF json
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_name name;
BEGIN
    SELECT view_name INTO v_name FROM report_view_status
    WHERE view_code = p_code AND is_published;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'report view "%" is not published', p_code
            USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN QUERY EXECUTE format('SELECT to_json(v) FROM %I v', v_name);
END;
$$;
