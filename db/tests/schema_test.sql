-- schema_test.sql — behaviour tests for the schema. Runs in one transaction and
-- rolls back, so it can be run against any migrated database:
--   scripts/db_test.sh
-- A failing expectation raises 'TEST FAILED: ...' and aborts the run.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;
SET LOCAL client_min_messages = warning;

-- ---------------------------------------------------------------- fixtures
INSERT INTO app_user (username, email, password_hash, role) VALUES
    ('t_admin',   't_admin@example.org',   'x', 'admin'),
    ('t_curator', 't_curator@example.org', 'x', 'curator'),
    ('t_contrib', 't_contrib@example.org', 'x', 'contributor');
INSERT INTO neighbourhood (district, name) VALUES ('T-Çankaya', 'T-Kızılay');
INSERT INTO place_type (code, name) VALUES ('t_cinema', 'Test cinema'), ('t_bookstore', 'Test bookstore');

CREATE FUNCTION pg_temp.uid(p text) RETURNS bigint LANGUAGE sql AS
    $$ SELECT user_id FROM app_user WHERE username = p $$;
CREATE FUNCTION pg_temp.tid(p text) RETURNS bigint LANGUAGE sql AS
    $$ SELECT place_type_id FROM place_type WHERE code = p $$;
CREATE FUNCTION pg_temp.nid() RETURNS bigint LANGUAGE sql AS
    $$ SELECT neighbourhood_id FROM neighbourhood WHERE name = 'T-Kızılay' $$;
CREATE FUNCTION pg_temp.new_place() RETURNS bigint LANGUAGE sql AS
    $$ INSERT INTO place (created_by) VALUES (pg_temp.uid('t_contrib')) RETURNING place_id $$;
CREATE FUNCTION pg_temp.ok(p_cond boolean, p_msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF p_cond IS NOT TRUE THEN RAISE EXCEPTION 'TEST FAILED: %', p_msg; END IF;
END $$;

-- ------------------------------------------------- 1. temporal derivations
DO $$
DECLARE p bigint := pg_temp.new_place(); r record;
BEGIN
    -- exact
    INSERT INTO place_name (place_id, name, valid_period)
    VALUES (p, 'Exact', '[1970-01-01,1985-01-01)')
    RETURNING possible_period, certain_period INTO r;
    PERFORM pg_temp.ok(r.possible_period = '[1970-01-01,1985-01-01)' AND r.certain_period = r.possible_period,
                       'exact row: possible = certain = valid_period');

    -- "opened sometime in the 1980s, closed between 2001 and 2004"
    INSERT INTO place_name (place_id, name, start_earliest, start_latest, end_earliest, end_latest)
    VALUES (p, 'Fuzzy', '1980-01-01', '1989-12-31', '2001-01-01', '2004-12-31')
    RETURNING possible_period, certain_period INTO r;
    PERFORM pg_temp.ok(r.possible_period = '[1980-01-01,2004-12-31)', 'fuzzy row: possible span');
    PERFORM pg_temp.ok(r.certain_period  = '[1989-12-31,2001-01-01)', 'fuzzy row: certain core');

    -- opened in the 1990s, still open
    INSERT INTO place_name (place_id, name, start_earliest, start_latest, is_ongoing)
    VALUES (p, 'Ongoing', '1990-01-01', '1999-12-31', true)
    RETURNING possible_period, certain_period INTO r;
    PERFORM pg_temp.ok(upper_inf(r.possible_period) AND r.certain_period = '[1999-12-31,)',
                       'ongoing fuzzy row: certain from start_latest onwards');

    -- start known roughly, end unknown: never certain
    INSERT INTO place_name (place_id, name, start_earliest, start_latest)
    VALUES (p, 'NoEnd', '1990-01-01', '1999-12-31')
    RETURNING possible_period, certain_period INTO r;
    PERFORM pg_temp.ok(isempty(r.certain_period) AND upper_inf(r.possible_period),
                       'unknown end: certain is empty, possible is open-ended');

    -- uncertainty windows that overlap: nothing is certain
    INSERT INTO place_name (place_id, name, start_earliest, start_latest, end_earliest, end_latest)
    VALUES (p, 'Blur', '1980-01-01', '1995-01-01', '1990-01-01', '2000-01-01')
    RETURNING certain_period INTO r;
    PERFORM pg_temp.ok(isempty(r.certain_period), 'overlapping windows: certain is empty');

    -- completely unknown dates are allowed
    INSERT INTO place_name (place_id, name, is_primary) VALUES (p, 'Unknown', false)
    RETURNING possible_period, certain_period INTO r;
    PERFORM pg_temp.ok(lower_inf(r.possible_period) AND upper_inf(r.possible_period) AND isempty(r.certain_period),
                       'all-NULL row: possible is unbounded, certain is empty');
END $$;

-- ---------------------------------------------- 2. temporal CHECK rejections
DO $$
DECLARE p bigint := pg_temp.new_place();
BEGIN
    BEGIN
        INSERT INTO place_name (place_id, name, valid_period, start_earliest)
        VALUES (p, 'x', '[1970-01-01,1980-01-01)', '1970-01-01');
        RAISE EXCEPTION 'TEST FAILED: exact + bounds accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;

    BEGIN
        INSERT INTO place_name (place_id, name, start_earliest, start_latest)
        VALUES (p, 'x', '1990-01-01', '1980-01-01');
        RAISE EXCEPTION 'TEST FAILED: start_earliest > start_latest accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;

    BEGIN
        INSERT INTO place_name (place_id, name, start_earliest, end_latest)
        VALUES (p, 'x', '1990-01-01', '1980-01-01');
        RAISE EXCEPTION 'TEST FAILED: end before start accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;

    BEGIN
        INSERT INTO place_name (place_id, name, valid_period, is_ongoing)
        VALUES (p, 'x', '[1970-01-01,1980-01-01)', true);
        RAISE EXCEPTION 'TEST FAILED: closed exact period flagged ongoing accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;

    BEGIN
        INSERT INTO place_name (place_id, name, valid_period) VALUES (p, 'x', '(,1980-01-01)');
        RAISE EXCEPTION 'TEST FAILED: exact period without a start accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;

    BEGIN
        INSERT INTO place_name (place_id, name, start_earliest, start_latest, end_earliest, end_latest)
        VALUES (p, 'x', '1970-01-01', '1970-01-01', '1980-01-01', '1980-01-01');
        RAISE EXCEPTION 'TEST FAILED: pinned-down row accepted in uncertain mode';
    EXCEPTION WHEN check_violation THEN NULL; END;

    BEGIN
        INSERT INTO place_name (place_id, name, start_latest, end_earliest, is_ongoing)
        VALUES (p, 'x', '1970-01-01', '1980-01-01', true);
        RAISE EXCEPTION 'TEST FAILED: ongoing row with an end bound accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;

    -- open-ended exact period is fine and must be flagged ongoing
    INSERT INTO place_name (place_id, name, valid_period, is_ongoing)
    VALUES (p, 'open', '[2000-01-01,)', true);
END $$;

-- ------------------------------------------------- 3. EXCLUDE: exact rows only
DO $$
DECLARE p bigint := pg_temp.new_place(); q bigint := pg_temp.new_place();
BEGIN
    INSERT INTO place_name (place_id, name, valid_period) VALUES (p, 'A', '[1970-01-01,1985-01-01)');
    INSERT INTO place_name (place_id, name, valid_period) VALUES (p, 'B', '[1985-01-01,1990-01-01)');  -- adjacent
    INSERT INTO place_name (place_id, name, valid_period) VALUES (q, 'A', '[1970-01-01,1985-01-01)');  -- other place

    BEGIN
        INSERT INTO place_name (place_id, name, valid_period) VALUES (p, 'C', '[1984-06-01,1986-01-01)');
        RAISE EXCEPTION 'TEST FAILED: overlapping exact primary names accepted';
    EXCEPTION WHEN exclusion_violation THEN NULL; END;

    -- an alias may overlap, and so may an uncertain row
    INSERT INTO place_name (place_id, name, valid_period, is_primary)
    VALUES (p, 'Alias', '[1975-01-01,1980-01-01)', false);
    INSERT INTO place_name (place_id, name, start_earliest, start_latest, end_earliest, end_latest)
    VALUES (p, 'Maybe', '1972-01-01', '1976-01-01', '1980-01-01', '1984-01-01');

    INSERT INTO place_address (place_id, neighbourhood_id, latitude, longitude, valid_period)
    VALUES (p, pg_temp.nid(), 39.92, 32.85, '[1970-01-01,1990-01-01)');
    BEGIN
        INSERT INTO place_address (place_id, neighbourhood_id, latitude, longitude, valid_period)
        VALUES (p, pg_temp.nid(), 39.93, 32.86, '[1989-01-01,1995-01-01)');
        RAISE EXCEPTION 'TEST FAILED: overlapping exact addresses accepted';
    EXCEPTION WHEN exclusion_violation THEN NULL; END;

    INSERT INTO place_type_assignment (place_id, place_type_id, valid_period)
    VALUES (p, pg_temp.tid('t_cinema'), '[1970-01-01,1990-01-01)');
    BEGIN
        INSERT INTO place_type_assignment (place_id, place_type_id, valid_period, is_ongoing)
        VALUES (p, pg_temp.tid('t_bookstore'), '[1980-01-01,)', true);
        RAISE EXCEPTION 'TEST FAILED: overlapping exact types accepted';
    EXCEPTION WHEN exclusion_violation THEN NULL; END;

    BEGIN
        INSERT INTO place_address (place_id, neighbourhood_id, latitude, longitude)
        VALUES (p, pg_temp.nid(), 95, 32.85);
        RAISE EXCEPTION 'TEST FAILED: latitude 95 accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;
END $$;

-- ------------------------------------------------------- 4. haversine + view
DO $$
DECLARE p bigint := pg_temp.new_place(); r record; d double precision;
BEGIN
    -- Kızılay -> Ulus is roughly 2.2 km
    d := haversine_km(39.9208, 32.8541, 39.9415, 32.8546);
    PERFORM pg_temp.ok(d BETWEEN 2.2 AND 2.4, format('haversine Kızılay–Ulus = %s km', round(d::numeric, 3)));
    PERFORM pg_temp.ok(haversine_km(39.9, 32.8, 39.9, 32.8) = 0, 'haversine of identical points is 0');

    INSERT INTO place_name (place_id, name, valid_period) VALUES (p, 'Old name', '[1960-01-01,1980-01-01)');
    INSERT INTO place_name (place_id, name, valid_period, is_ongoing) VALUES (p, 'New name', '[1980-01-01,)', true);
    INSERT INTO place_name (place_id, name, valid_period, is_ongoing, is_primary)
    VALUES (p, 'Nickname', '[1990-01-01,)', true, false);
    INSERT INTO place_address (place_id, neighbourhood_id, latitude, longitude, valid_period)
    VALUES (p, pg_temp.nid(), 39.92, 32.85, '[1960-01-01,1975-01-01)');
    INSERT INTO place_address (place_id, neighbourhood_id, latitude, longitude, start_earliest, start_latest, is_ongoing)
    VALUES (p, pg_temp.nid(), 39.93, 32.86, '1975-01-01', '1978-01-01', true);
    INSERT INTO place_type_assignment (place_id, place_type_id) VALUES (p, pg_temp.tid('t_cinema'));

    SELECT * INTO r FROM place_current WHERE place_id = p;
    PERFORM pg_temp.ok(r.name = 'New name', 'place_current picks the latest primary name, not an alias');
    PERFORM pg_temp.ok(r.latitude = 39.93, 'place_current picks the latest address');
    PERFORM pg_temp.ok(r.place_type_id = pg_temp.tid('t_cinema'), 'place_current picks the type');
END $$;

-- --------------------------------------------------- 5. review triggers + log
DO $$
DECLARE p bigint := pg_temp.new_place(); s bigint; n int;
BEGIN
    INSERT INTO submission (submitted_by, kind, title, body)
    VALUES (pg_temp.uid('t_contrib'), 'memory', 'First film I saw', 'It was 1987...')
    RETURNING submission_id INTO s;
    INSERT INTO submission_place VALUES (s, p);

    BEGIN
        UPDATE submission SET status = 'approved' WHERE submission_id = s;
        RAISE EXCEPTION 'TEST FAILED: approval without reviewer accepted';
    EXCEPTION WHEN not_null_violation THEN NULL; END;

    BEGIN
        UPDATE submission SET status = 'approved', reviewed_by = pg_temp.uid('t_contrib') WHERE submission_id = s;
        RAISE EXCEPTION 'TEST FAILED: contributor approved a submission';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;

    UPDATE submission SET status = 'approved', reviewed_by = pg_temp.uid('t_curator'), review_note = 'ok'
    WHERE submission_id = s;
    PERFORM pg_temp.ok((SELECT reviewed_at IS NOT NULL FROM submission WHERE submission_id = s),
                       'reviewed_at stamped by trigger');
    SELECT count(*) INTO n FROM moderation_log
    WHERE action = 'submission_approved' AND target_kind = 'submission' AND target_id = s;
    PERFORM pg_temp.ok(n = 1, 'submission approval logged exactly once');

    BEGIN
        UPDATE submission SET status = 'rejected' WHERE submission_id = s;
        RAISE EXCEPTION 'TEST FAILED: reviewed submission changed again';
    EXCEPTION WHEN check_violation THEN NULL; END;

    UPDATE place SET review_status = 'approved', reviewed_by = pg_temp.uid('t_admin') WHERE place_id = p;
    SELECT count(*) INTO n FROM moderation_log WHERE action = 'place_approved' AND target_id = p;
    PERFORM pg_temp.ok(n = 1, 'place approval logged');

    BEGIN
        INSERT INTO submission (submitted_by, kind, title) VALUES (pg_temp.uid('t_contrib'), 'photo', 'empty');
        RAISE EXCEPTION 'TEST FAILED: submission without body or file accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;
END $$;

-- ------------------------------------------------------------------ 6. merge
DO $$
DECLARE
    src bigint := pg_temp.new_place();
    tgt bigint := pg_temp.new_place();
    old bigint := pg_temp.new_place();
    s1 bigint; s2 bigint; c bigint; m bigint; n int; snap jsonb;
BEGIN
    -- target: two exact names + address + type
    INSERT INTO place_name (place_id, name, valid_period) VALUES (tgt, 'Büyük Sinema', '[1949-01-01,1965-01-01)');
    INSERT INTO place_name (place_id, name, valid_period) VALUES (tgt, 'Yeni Büyük', '[1965-01-01,1979-01-01)');
    INSERT INTO place_address (place_id, neighbourhood_id, latitude, longitude, valid_period)
    VALUES (tgt, pg_temp.nid(), 39.9200, 32.8540, '[1949-01-01,1979-01-01)');
    INSERT INTO place_type_assignment (place_id, place_type_id, valid_period)
    VALUES (tgt, pg_temp.tid('t_cinema'), '[1949-01-01,1979-01-01)');

    -- source: an identical name row (-> dropped), an exact name that conflicts
    -- with the target's (-> alias), a later non-conflicting name, an overlapping
    -- address (-> dropped), a later address, an identical type row, and a
    -- lifetime the target lacks
    INSERT INTO place_name (place_id, name, valid_period) VALUES (src, 'büyük sinema', '[1949-01-01,1965-01-01)');
    INSERT INTO place_name (place_id, name, valid_period) VALUES (src, 'Büyük Sineması', '[1965-01-01,1970-01-01)');
    INSERT INTO place_name (place_id, name, valid_period) VALUES (src, 'Büyük Çarşı', '[1980-01-01,1995-01-01)');
    INSERT INTO place_address (place_id, neighbourhood_id, latitude, longitude, valid_period)
    VALUES (src, pg_temp.nid(), 39.9201, 32.8541, '[1955-01-01,1979-01-01)');
    INSERT INTO place_address (place_id, neighbourhood_id, latitude, longitude, valid_period)
    VALUES (src, pg_temp.nid(), 39.9300, 32.8600, '[1980-01-01,1995-01-01)');
    INSERT INTO place_type_assignment (place_id, place_type_id, valid_period)
    VALUES (src, pg_temp.tid('t_cinema'), '[1949-01-01,1979-01-01)');
    UPDATE place SET start_earliest = '1945-01-01', start_latest = '1949-12-31' WHERE place_id = src;

    -- links: one submission on both, one only on source; a collection on source
    INSERT INTO submission (submitted_by, kind, title, body) VALUES (pg_temp.uid('t_contrib'), 'memory', 'both', 'b')
    RETURNING submission_id INTO s1;
    INSERT INTO submission (submitted_by, kind, title, body) VALUES (pg_temp.uid('t_contrib'), 'memory', 'src only', 'b')
    RETURNING submission_id INTO s2;
    INSERT INTO submission_place VALUES (s1, src), (s1, tgt), (s2, src);
    INSERT INTO collection (title, created_by) VALUES ('T collection', pg_temp.uid('t_curator'))
    RETURNING collection_id INTO c;
    INSERT INTO collection_place (collection_id, place_id) VALUES (c, src);

    -- an earlier merge into the source, to check chains stay flat
    PERFORM merge_places(old, src, pg_temp.uid('t_curator'));

    BEGIN
        PERFORM merge_places(src, tgt, pg_temp.uid('t_contrib'));
        RAISE EXCEPTION 'TEST FAILED: contributor merged places';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
        PERFORM merge_places(src, src, pg_temp.uid('t_curator'));
        RAISE EXCEPTION 'TEST FAILED: self-merge accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;

    m := merge_places(src, tgt, pg_temp.uid('t_curator'), 'same building');

    PERFORM pg_temp.ok((SELECT status = 'merged' AND merged_into_id = tgt FROM place WHERE place_id = src),
                       'source is marked merged into target');
    PERFORM pg_temp.ok((SELECT merged_into_id = tgt FROM place WHERE place_id = old),
                       'earlier merge is re-pointed to the final target');
    PERFORM pg_temp.ok(NOT EXISTS (SELECT 1 FROM place_name WHERE place_id = src)
                   AND NOT EXISTS (SELECT 1 FROM place_address WHERE place_id = src)
                   AND NOT EXISTS (SELECT 1 FROM place_type_assignment WHERE place_id = src)
                   AND NOT EXISTS (SELECT 1 FROM submission_place WHERE place_id = src)
                   AND NOT EXISTS (SELECT 1 FROM collection_place WHERE place_id = src),
                       'nothing is left attached to the source');

    SELECT count(*) INTO n FROM place_name WHERE place_id = tgt;
    PERFORM pg_temp.ok(n = 4, format('target has 4 names after merge (got %s)', n));
    PERFORM pg_temp.ok((SELECT NOT is_primary FROM place_name WHERE place_id = tgt AND name = 'Büyük Sineması'),
                       'conflicting exact name was demoted to an alias');
    PERFORM pg_temp.ok((SELECT is_primary FROM place_name WHERE place_id = tgt AND name = 'Büyük Çarşı'),
                       'non-conflicting name stays primary');

    SELECT count(*) INTO n FROM place_address WHERE place_id = tgt;
    PERFORM pg_temp.ok(n = 2, format('target has 2 addresses after merge (got %s)', n));
    SELECT count(*) INTO n FROM place_type_assignment WHERE place_id = tgt;
    PERFORM pg_temp.ok(n = 1, format('target has 1 type row after merge (got %s)', n));
    SELECT count(*) INTO n FROM submission_place WHERE place_id = tgt;
    PERFORM pg_temp.ok(n = 2, format('target has 2 submissions after merge (got %s)', n));
    PERFORM pg_temp.ok(EXISTS (SELECT 1 FROM collection_place WHERE collection_id = c AND place_id = tgt),
                       'collection membership moved to target');
    PERFORM pg_temp.ok((SELECT start_earliest = '1945-01-01' FROM place WHERE place_id = tgt),
                       'target with unknown lifetime inherits the source lifetime');

    SELECT source_snapshot INTO snap FROM place_merge WHERE merge_id = m;
    PERFORM pg_temp.ok(jsonb_array_length(snap -> 'names') = 3 AND jsonb_array_length(snap -> 'addresses') = 2,
                       'snapshot keeps every source name and address, including dropped ones');
    PERFORM pg_temp.ok(EXISTS (SELECT 1 FROM moderation_log WHERE action = 'places_merged' AND target_id = tgt),
                       'merge is logged');

    -- frozen source
    BEGIN
        INSERT INTO place_name (place_id, name) VALUES (src, 'late');
        RAISE EXCEPTION 'TEST FAILED: name added to a merged place';
    EXCEPTION WHEN check_violation THEN NULL; END;
    BEGIN
        INSERT INTO submission_place VALUES (s2, src);
        RAISE EXCEPTION 'TEST FAILED: submission linked to a merged place';
    EXCEPTION WHEN check_violation THEN NULL; END;
    BEGIN
        PERFORM merge_places(src, tgt, pg_temp.uid('t_curator'));
        RAISE EXCEPTION 'TEST FAILED: merged place merged again';
    EXCEPTION WHEN check_violation THEN NULL; END;
END $$;

-- ------------------------------------------------- 7. subtype detail fields
DO $$
DECLARE
    p bigint := pg_temp.new_place();
    t bigint := pg_temp.tid('t_cinema');
    f_screens bigint := (SELECT field_id FROM detail_field_catalog WHERE column_name = 'screen_count');
    f_stage   bigint := (SELECT field_id FROM detail_field_catalog WHERE column_name = 'has_stage');
    src bigint := pg_temp.new_place(); tgt bigint := pg_temp.new_place();
    tbl name;
BEGIN
    BEGIN
        PERFORM add_detail_field(t, f_screens, pg_temp.uid('t_curator'));
        RAISE EXCEPTION 'TEST FAILED: curator ran DDL';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;

    tbl := add_detail_field(t, f_screens, pg_temp.uid('t_admin'));
    PERFORM pg_temp.ok(tbl = 'place_detail_t_cinema', 'detail table is named after the type code');
    PERFORM add_detail_field(t, f_stage, pg_temp.uid('t_admin'));

    BEGIN
        PERFORM add_detail_field(t, f_screens, pg_temp.uid('t_admin'));
        RAISE EXCEPTION 'TEST FAILED: same field added twice';
    EXCEPTION WHEN unique_violation THEN NULL; END;

    PERFORM set_place_detail(p, t, f_screens, '3');
    PERFORM set_place_detail(p, t, f_stage, 'true');
    PERFORM set_place_detail(p, t, f_screens, '4');
    PERFORM pg_temp.ok(get_place_details(p, t) = '{"screen_count": 4, "has_stage": true}'::jsonb,
                       format('detail values round-trip (got %s)', get_place_details(p, t)));
    PERFORM pg_temp.ok(get_place_details(p, pg_temp.tid('t_bookstore')) = '{}'::jsonb,
                       'type without a detail table yields {}');

    BEGIN
        PERFORM set_place_detail(p, t, f_screens, 'three');
        RAISE EXCEPTION 'TEST FAILED: non-integer accepted for an integer field';
    EXCEPTION WHEN invalid_text_representation THEN NULL; END;
    BEGIN
        PERFORM set_place_detail(p, pg_temp.tid('t_bookstore'), f_screens, '1');
        RAISE EXCEPTION 'TEST FAILED: field written for a type that does not have it';
    EXCEPTION WHEN foreign_key_violation THEN NULL; END;

    -- detail rows follow a merge
    PERFORM set_place_detail(src, t, f_screens, '2');
    PERFORM merge_places(src, tgt, pg_temp.uid('t_curator'));
    PERFORM pg_temp.ok(get_place_details(tgt, t) ->> 'screen_count' = '2', 'detail row moved with the merge');
END $$;

-- --------------------------------------------------------- 8. log partitions
DO $$
DECLARE n int; a name;
BEGIN
    PERFORM pg_temp.ok((SELECT count(*) = 3 FROM moderation_log_partition WHERE state = 'attached'),
                       'three partitions exist after migration');

    INSERT INTO moderation_log (logged_at, actor_id, action, target_kind, note)
    VALUES ('2025-06-01 12:00+00', pg_temp.uid('t_admin'), 'role_changed', 'user', 'old entry');
    PERFORM pg_temp.ok((SELECT count(*) = 1 FROM moderation_log_2025), 'row routed to the 2025 partition');

    BEGIN
        INSERT INTO moderation_log (logged_at, action, target_kind) VALUES ('2031-06-01+00', 'role_changed', 'user');
        RAISE EXCEPTION 'TEST FAILED: row without a partition accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;

    PERFORM create_moderation_log_partition(2028, pg_temp.uid('t_admin'));
    INSERT INTO moderation_log (logged_at, action, target_kind) VALUES ('2028-03-01+00', 'role_changed', 'user');
    BEGIN
        PERFORM create_moderation_log_partition(2028, pg_temp.uid('t_admin'));
        RAISE EXCEPTION 'TEST FAILED: partition created twice';
    EXCEPTION WHEN duplicate_table THEN NULL; END;

    BEGIN
        PERFORM detach_moderation_log_partition(2028, pg_temp.uid('t_admin'));
        RAISE EXCEPTION 'TEST FAILED: future partition detached';
    EXCEPTION WHEN check_violation THEN NULL; END;

    a := detach_moderation_log_partition(2025, pg_temp.uid('t_admin'));
    PERFORM pg_temp.ok(a = 'moderation_log_archive_2025', 'archive table name');
    PERFORM pg_temp.ok(NOT EXISTS (SELECT 1 FROM moderation_log WHERE note = 'old entry'),
                       'detached rows are gone from the live log');
    SELECT count(*) INTO n FROM read_moderation_log_archive(2025) WHERE note = 'old entry';
    PERFORM pg_temp.ok(n = 1, 'detached rows are readable from the archive');
    PERFORM pg_temp.ok((SELECT state = 'archived' FROM moderation_log_partition WHERE log_year = 2025),
                       'partition listed as archived');
END $$;

-- ------------------------------------------------ 9. managed indexes + views
DO $$
DECLARE
    p bigint := pg_temp.new_place();
    t bigint;
    n int;
BEGIN
    PERFORM create_managed_index('place_name_trgm', pg_temp.uid('t_admin'));
    PERFORM pg_temp.ok((SELECT is_created FROM managed_index_status WHERE index_code = 'place_name_trgm'),
                       'managed index reported as created');
    PERFORM drop_managed_index('place_name_trgm', pg_temp.uid('t_admin'));
    PERFORM pg_temp.ok((SELECT NOT is_created FROM managed_index_status WHERE index_code = 'place_name_trgm'),
                       'managed index reported as dropped');
    BEGIN
        PERFORM create_managed_index('nope', pg_temp.uid('t_admin'));
        RAISE EXCEPTION 'TEST FAILED: unknown index code accepted';
    EXCEPTION WHEN undefined_object THEN NULL; END;
    -- every seeded definition must be valid DDL
    PERFORM create_managed_index(index_code, pg_temp.uid('t_admin')) FROM managed_index;

    -- a closed, approved cinema for the report views
    INSERT INTO place_type (code, name) VALUES ('cinema', 'Cinema')
    ON CONFLICT (code) DO NOTHING;
    SELECT place_type_id INTO t FROM place_type WHERE code = 'cinema';
    UPDATE place SET start_earliest = '1950-01-01', start_latest = '1955-01-01',
                     end_earliest = '2010-01-01', end_latest = '2012-01-01',
                     review_status = 'approved', reviewed_by = pg_temp.uid('t_curator')
    WHERE place_id = p;
    INSERT INTO place_name (place_id, name) VALUES (p, 'Report Sineması');
    INSERT INTO place_address (place_id, neighbourhood_id, latitude, longitude)
    VALUES (p, pg_temp.nid(), 39.92, 32.85);
    INSERT INTO place_type_assignment (place_id, place_type_id) VALUES (p, t);

    BEGIN
        PERFORM read_report_view('closed_cinemas');
        RAISE EXCEPTION 'TEST FAILED: unpublished view was readable';
    EXCEPTION WHEN undefined_table THEN NULL; END;

    PERFORM publish_report_view('closed_cinemas', pg_temp.uid('t_admin'));
    PERFORM publish_report_view('type_trend', pg_temp.uid('t_admin'));
    PERFORM pg_temp.ok((SELECT bool_and(is_published) FROM report_view_status), 'report views published');

    SELECT count(*) INTO n FROM read_report_view('closed_cinemas') v WHERE v ->> 'name' = 'Report Sineması';
    PERFORM pg_temp.ok(n = 1, 'closed cinema appears in mv_closed_cinemas');

    -- possible until 2012, certain until 2010: the 20-year window must show both
    SELECT count(*) INTO n FROM read_report_view('type_trend') v
    WHERE v ->> 'place_type' = 'Cinema' AND (v ->> 'year')::int = 2009 AND (v ->> 'confirmed_count')::int = 1;
    PERFORM pg_temp.ok(n = 1, 'type_trend counts the cinema as confirmed in 2009');
    SELECT count(*) INTO n FROM read_report_view('type_trend') v
    WHERE v ->> 'place_type' = 'Cinema' AND (v ->> 'year')::int = 2011
      AND (v ->> 'confirmed_count')::int = 0 AND (v ->> 'possible_count')::int = 1;
    PERFORM pg_temp.ok(n = 1, 'type_trend counts the cinema as only possible in 2011');

    PERFORM refresh_report_view('closed_cinemas', pg_temp.uid('t_admin'));
    PERFORM drop_report_view('closed_cinemas', pg_temp.uid('t_admin'));
    PERFORM pg_temp.ok((SELECT NOT is_published FROM report_view_status WHERE view_code = 'closed_cinemas'),
                       'report view dropped');
END $$;

ROLLBACK;
\echo 'schema_test.sql: all tests passed'
