-- 003_merge.sql — duplicate handling and the merge transaction

-- A curator's "these two are NOT the same place" decision, so the pair stops
-- showing up as a duplicate candidate. Stored with the smaller id first.
CREATE TABLE duplicate_dismissal (
    place_a_id   bigint NOT NULL REFERENCES place (place_id) ON DELETE CASCADE,
    place_b_id   bigint NOT NULL REFERENCES place (place_id) ON DELETE CASCADE,
    dismissed_by bigint NOT NULL REFERENCES app_user (user_id),
    dismissed_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (place_a_id, place_b_id),
    CONSTRAINT duplicate_dismissal_order_ck CHECK (place_a_id < place_b_id)
);

-- A dismissal is a statement about two live records, so neither may be merged.
CREATE FUNCTION trg_dismissal_reject_merged() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM place
               WHERE place_id IN (NEW.place_a_id, NEW.place_b_id) AND status = 'merged'
               FOR KEY SHARE) THEN
        RAISE EXCEPTION 'a merged place cannot be part of a duplicate decision'
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER duplicate_dismissal_reject_merged BEFORE INSERT OR UPDATE ON duplicate_dismissal
    FOR EACH ROW EXECUTE FUNCTION trg_dismissal_reject_merged();

-- One row per merge. source_snapshot keeps the complete pre-merge state of the
-- source place, so nothing the merge drops is ever lost.
CREATE TABLE place_merge (
    merge_id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    source_place_id bigint NOT NULL UNIQUE REFERENCES place (place_id),
    target_place_id bigint NOT NULL REFERENCES place (place_id),
    merged_by       bigint NOT NULL REFERENCES app_user (user_id),
    merged_at       timestamptz NOT NULL DEFAULT now(),
    note            text,
    source_snapshot jsonb NOT NULL,
    CONSTRAINT place_merge_distinct_ck CHECK (source_place_id <> target_place_id)
);
CREATE INDEX place_merge_target_idx ON place_merge (target_place_id);

-- ---------------------------------------------------------------------------
-- The merge state of a place row.
--
-- A place becomes 'merged' only through a recorded merge, and a merged row
-- never changes again except to follow its target when the target is itself
-- merged later. This is what rejects an edit of a merged place's lifetime or
-- description, an "unmerge" by hand, and a merge without a place_merge row.
-- ---------------------------------------------------------------------------
CREATE FUNCTION trg_place_merge_state() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    -- merged_into_id may move; updated_at is stamped by another trigger; the
    -- generated columns are not yet computed for NEW in a BEFORE trigger.
    c_ignored CONSTANT text[] := ARRAY['merged_into_id', 'updated_at', 'possible_period', 'certain_period'];
BEGIN
    IF OLD.status = 'merged' THEN
        IF (to_jsonb(NEW) - c_ignored) IS DISTINCT FROM (to_jsonb(OLD) - c_ignored) THEN
            RAISE EXCEPTION 'place % has been merged into another place and is frozen', OLD.place_id
                USING ERRCODE = 'check_violation';
        END IF;
        IF NEW.merged_into_id IS DISTINCT FROM OLD.merged_into_id
           AND NOT EXISTS (SELECT 1 FROM place_merge
                           WHERE source_place_id = OLD.merged_into_id
                             AND target_place_id = NEW.merged_into_id) THEN
            RAISE EXCEPTION 'place % has been merged into another place and is frozen', OLD.place_id
                USING ERRCODE = 'check_violation';
        END IF;
    ELSIF NEW.status = 'merged'
          AND NOT EXISTS (SELECT 1 FROM place_merge
                          WHERE source_place_id = NEW.place_id
                            AND target_place_id = NEW.merged_into_id) THEN
        RAISE EXCEPTION 'a place is marked as merged only by merge_places()'
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER place_merge_state BEFORE UPDATE ON place
    FOR EACH ROW EXECUTE FUNCTION trg_place_merge_state();

-- ---------------------------------------------------------------------------
-- merge_places(source, target, actor, note) -> merge_id
--
-- Folds the source place into the target. A function body runs inside the
-- caller's transaction, so either every step below happens or none does; the
-- application additionally issues it inside an explicit BEGIN/COMMIT.
--
-- Which places: both active; neither rejected; an approved source only into an
-- approved target. A merge therefore never hides public data and never
-- publishes rejected data.
--
-- Conflict rules (see docs/SCHEMA_DECISIONS.md §5). "Conflicts" means the
-- certain periods overlap, which is what the overlap constraints forbid.
--   names      identical rows are dropped (a primary name is never dropped in
--              favour of an alias); a primary name that conflicts with one of
--              the target's is kept but demoted to an alias, and so is one
--              with no certain period at all when the target has a primary
--              name: undated, it cannot conflict, and it would otherwise
--              compete with the target's name for "current name"
--   addresses  identical rows are dropped; an exact row is trimmed to the part
--   / types    the target does not already cover (and dropped when nothing is
--              left); an uncertain row that conflicts is dropped. The target
--              is the canonical record.
--   links      submissions and collections are re-pointed, duplicates removed
--   dismissals "not the same place" decisions about the source carry over to
--              the target
--   details    a subtype detail row moves only if the target has none
-- Everything the source had before the merge is in place_merge.source_snapshot.
-- ---------------------------------------------------------------------------
CREATE FUNCTION merge_places(p_source bigint, p_target bigint, p_actor bigint, p_note text DEFAULT NULL)
RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
    v_locked        int;
    v_source_review text;
    v_target_review text;
    v_snapshot      jsonb;
    v_merge_id      bigint;
    v_tbl           name;
    v_row           jsonb;
    r               record;
BEGIN
    IF p_source = p_target THEN
        RAISE EXCEPTION 'a place cannot be merged into itself' USING ERRCODE = 'check_violation';
    END IF;
    PERFORM assert_role(p_actor, 'curator', 'admin');

    -- Lock both rows in id order so two concurrent merges cannot deadlock.
    SELECT count(*) INTO v_locked
    FROM (SELECT 1 FROM place
          WHERE place_id IN (p_source, p_target) AND status = 'active'
          ORDER BY place_id
          FOR UPDATE) locked;
    IF v_locked <> 2 THEN
        RAISE EXCEPTION 'both places must exist and be active (source %, target %)',
            p_source, p_target USING ERRCODE = 'check_violation';
    END IF;

    SELECT review_status INTO v_source_review FROM place WHERE place_id = p_source;
    SELECT review_status INTO v_target_review FROM place WHERE place_id = p_target;
    IF 'rejected' IN (v_source_review, v_target_review) THEN
        RAISE EXCEPTION 'a rejected place cannot take part in a merge'
            USING ERRCODE = 'check_violation';
    END IF;
    IF v_source_review = 'approved' AND v_target_review <> 'approved' THEN
        RAISE EXCEPTION 'an approved place cannot be merged into a pending one; approve the target first or merge in the other direction'
            USING ERRCODE = 'check_violation';
    END IF;

    -- snapshot ---------------------------------------------------------------
    SELECT jsonb_build_object(
        'place',          to_jsonb(p),
        'names',          (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.place_name_id), '[]')
                           FROM place_name x WHERE x.place_id = p_source),
        'addresses',      (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.place_address_id), '[]')
                           FROM place_address x WHERE x.place_id = p_source),
        'types',          (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.place_type_assignment_id), '[]')
                           FROM place_type_assignment x WHERE x.place_id = p_source),
        'submission_ids', (SELECT coalesce(jsonb_agg(x.submission_id ORDER BY x.submission_id), '[]')
                           FROM submission_place x WHERE x.place_id = p_source),
        'collections',    (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.collection_id), '[]')
                           FROM collection_place x WHERE x.place_id = p_source),
        'dismissals',     (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.place_a_id, x.place_b_id), '[]')
                           FROM duplicate_dismissal x WHERE p_source IN (x.place_a_id, x.place_b_id)),
        'details',        '{}'::jsonb)
    INTO v_snapshot
    FROM place p WHERE p.place_id = p_source;

    -- Subtype detail rows of the source, keyed by detail table name.
    FOR v_tbl IN SELECT detail_table FROM place_type WHERE detail_table IS NOT NULL LOOP
        EXECUTE format('SELECT to_jsonb(d) - ''place_id'' FROM %I d WHERE d.place_id = $1', v_tbl)
            INTO v_row USING p_source;
        IF v_row IS NOT NULL THEN
            v_snapshot := jsonb_set(v_snapshot, ARRAY['details', v_tbl::text], v_row);
        END IF;
    END LOOP;

    -- names -----------------------------------------------------------------
    DELETE FROM place_name s
    WHERE s.place_id = p_source
      AND EXISTS (SELECT 1 FROM place_name t
                  WHERE t.place_id = p_target
                    AND lower(t.name) = lower(s.name)
                    AND (t.is_primary OR NOT s.is_primary)
                    AND ROW(t.valid_period, t.start_earliest, t.start_latest,
                            t.end_earliest, t.end_latest, t.is_ongoing)
                        IS NOT DISTINCT FROM
                        ROW(s.valid_period, s.start_earliest, s.start_latest,
                            s.end_earliest, s.end_latest, s.is_ongoing));

    UPDATE place_name s
    SET is_primary = false
    WHERE s.place_id = p_source
      AND s.is_primary
      AND EXISTS (SELECT 1 FROM place_name t
                  WHERE t.place_id = p_target AND t.is_primary
                    AND (t.certain_period && s.certain_period
                         OR isempty(s.certain_period)));

    UPDATE place_name SET place_id = p_target WHERE place_id = p_source;

    -- addresses -------------------------------------------------------------
    DELETE FROM place_address s
    WHERE s.place_id = p_source
      AND EXISTS (SELECT 1 FROM place_address t
                  WHERE t.place_id = p_target
                    AND t.neighbourhood_id = s.neighbourhood_id
                    AND t.latitude = s.latitude AND t.longitude = s.longitude
                    AND t.address_text IS NOT DISTINCT FROM s.address_text
                    AND ROW(t.valid_period, t.start_earliest, t.start_latest,
                            t.end_earliest, t.end_latest, t.is_ongoing)
                        IS NOT DISTINCT FROM
                        ROW(s.valid_period, s.start_earliest, s.start_latest,
                            s.end_earliest, s.end_latest, s.is_ongoing));

    DELETE FROM place_address s
    WHERE s.place_id = p_source
      AND s.valid_period IS NULL
      AND EXISTS (SELECT 1 FROM place_address t
                  WHERE t.place_id = p_target AND t.certain_period && s.certain_period);

    -- Exact rows: what is left of the period after taking away every span the
    -- target is certain about. The multirange difference can leave no piece,
    -- one piece, or several (when a target row lies inside the source row).
    FOR r IN
        SELECT s.place_address_id AS id,
               datemultirange(s.valid_period) - range_agg(t.certain_period) AS remainder
        FROM place_address s
        JOIN place_address t ON t.place_id = p_target AND t.certain_period && s.valid_period
        WHERE s.place_id = p_source AND s.valid_period IS NOT NULL
        GROUP BY s.place_address_id, s.valid_period
    LOOP
        IF isempty(r.remainder) THEN
            DELETE FROM place_address WHERE place_address_id = r.id;
        ELSE
            UPDATE place_address s
            SET valid_period = piece.span, is_ongoing = upper_inf(piece.span)
            FROM unnest(r.remainder) WITH ORDINALITY AS piece (span, n)
            WHERE s.place_address_id = r.id AND piece.n = 1;

            INSERT INTO place_address (place_id, address_text, neighbourhood_id, latitude, longitude,
                                       created_by, created_at, valid_period, is_ongoing)
            SELECT s.place_id, s.address_text, s.neighbourhood_id, s.latitude, s.longitude,
                   s.created_by, s.created_at, piece.span, upper_inf(piece.span)
            FROM place_address s
            CROSS JOIN unnest(r.remainder) WITH ORDINALITY AS piece (span, n)
            WHERE s.place_address_id = r.id AND piece.n > 1;
        END IF;
    END LOOP;

    UPDATE place_address SET place_id = p_target WHERE place_id = p_source;

    -- types (same rules as addresses) ------------------------------------------
    DELETE FROM place_type_assignment s
    WHERE s.place_id = p_source
      AND EXISTS (SELECT 1 FROM place_type_assignment t
                  WHERE t.place_id = p_target
                    AND t.place_type_id = s.place_type_id
                    AND ROW(t.valid_period, t.start_earliest, t.start_latest,
                            t.end_earliest, t.end_latest, t.is_ongoing)
                        IS NOT DISTINCT FROM
                        ROW(s.valid_period, s.start_earliest, s.start_latest,
                            s.end_earliest, s.end_latest, s.is_ongoing));

    DELETE FROM place_type_assignment s
    WHERE s.place_id = p_source
      AND s.valid_period IS NULL
      AND EXISTS (SELECT 1 FROM place_type_assignment t
                  WHERE t.place_id = p_target AND t.certain_period && s.certain_period);

    FOR r IN
        SELECT s.place_type_assignment_id AS id,
               datemultirange(s.valid_period) - range_agg(t.certain_period) AS remainder
        FROM place_type_assignment s
        JOIN place_type_assignment t ON t.place_id = p_target AND t.certain_period && s.valid_period
        WHERE s.place_id = p_source AND s.valid_period IS NOT NULL
        GROUP BY s.place_type_assignment_id, s.valid_period
    LOOP
        IF isempty(r.remainder) THEN
            DELETE FROM place_type_assignment WHERE place_type_assignment_id = r.id;
        ELSE
            UPDATE place_type_assignment s
            SET valid_period = piece.span, is_ongoing = upper_inf(piece.span)
            FROM unnest(r.remainder) WITH ORDINALITY AS piece (span, n)
            WHERE s.place_type_assignment_id = r.id AND piece.n = 1;

            INSERT INTO place_type_assignment (place_id, place_type_id, created_by, created_at,
                                               valid_period, is_ongoing)
            SELECT s.place_id, s.place_type_id, s.created_by, s.created_at,
                   piece.span, upper_inf(piece.span)
            FROM place_type_assignment s
            CROSS JOIN unnest(r.remainder) WITH ORDINALITY AS piece (span, n)
            WHERE s.place_type_assignment_id = r.id AND piece.n > 1;
        END IF;
    END LOOP;

    UPDATE place_type_assignment SET place_id = p_target WHERE place_id = p_source;

    -- links -----------------------------------------------------------------
    DELETE FROM submission_place s
    WHERE s.place_id = p_source
      AND EXISTS (SELECT 1 FROM submission_place t
                  WHERE t.place_id = p_target AND t.submission_id = s.submission_id);
    UPDATE submission_place SET place_id = p_target WHERE place_id = p_source;

    -- a collection that holds both keeps the target's row, and the source's
    -- note when the target's row has none
    UPDATE collection_place t
    SET note = s.note
    FROM collection_place s
    WHERE s.place_id = p_source AND t.place_id = p_target
      AND t.collection_id = s.collection_id AND t.note IS NULL;
    DELETE FROM collection_place s
    WHERE s.place_id = p_source
      AND EXISTS (SELECT 1 FROM collection_place t
                  WHERE t.place_id = p_target AND t.collection_id = s.collection_id);
    UPDATE collection_place SET place_id = p_target WHERE place_id = p_source;

    -- dismissals: "source is not X" becomes "target is not X"; a dismissal of
    -- the pair being merged is overruled by the merge itself
    INSERT INTO duplicate_dismissal (place_a_id, place_b_id, dismissed_by, dismissed_at)
    SELECT least(p_target, d.other_id), greatest(p_target, d.other_id), d.dismissed_by, d.dismissed_at
    FROM (SELECT CASE WHEN place_a_id = p_source THEN place_b_id ELSE place_a_id END AS other_id,
                 dismissed_by, dismissed_at
          FROM duplicate_dismissal
          WHERE p_source IN (place_a_id, place_b_id)) d
    WHERE d.other_id <> p_target
    ON CONFLICT (place_a_id, place_b_id) DO NOTHING;
    DELETE FROM duplicate_dismissal WHERE p_source IN (place_a_id, place_b_id);

    -- subtype detail tables (created dynamically, see 004) --------------------
    FOR v_tbl IN SELECT detail_table FROM place_type WHERE detail_table IS NOT NULL LOOP
        EXECUTE format(
            'DELETE FROM %1$I s WHERE s.place_id = $1
               AND EXISTS (SELECT 1 FROM %1$I t WHERE t.place_id = $2)', v_tbl)
            USING p_source, p_target;
        EXECUTE format('UPDATE %I SET place_id = $2 WHERE place_id = $1', v_tbl)
            USING p_source, p_target;
    END LOOP;

    -- lifetime: the target keeps its own unless it has no dates at all. A
    -- target known only to be "still open" takes the dates of a source that is
    -- also still open.
    UPDATE place t
    SET valid_period   = s.valid_period,
        start_earliest = s.start_earliest,
        start_latest   = s.start_latest,
        end_earliest   = s.end_earliest,
        end_latest     = s.end_latest,
        is_ongoing     = s.is_ongoing
    FROM place s
    WHERE t.place_id = p_target AND s.place_id = p_source
      AND t.valid_period IS NULL
      AND (NOT t.is_ongoing OR s.is_ongoing)
      AND t.start_earliest IS NULL AND t.start_latest IS NULL
      AND t.end_earliest IS NULL AND t.end_latest IS NULL;

    -- record the merge, then retire the source and keep earlier chains flat.
    -- The record comes first: trg_place_merge_state requires it.
    INSERT INTO place_merge (source_place_id, target_place_id, merged_by, note, source_snapshot)
    VALUES (p_source, p_target, p_actor, p_note, v_snapshot)
    RETURNING merge_id INTO v_merge_id;

    UPDATE place SET merged_into_id = p_target WHERE merged_into_id = p_source;
    UPDATE place SET status = 'merged', merged_into_id = p_target WHERE place_id = p_source;

    INSERT INTO moderation_log (actor_id, action, target_kind, target_id, note)
    VALUES (p_actor, 'places_merged', 'place', p_target,
            format('place %s merged into place %s (merge %s)', p_source, p_target, v_merge_id));

    RETURN v_merge_id;
END;
$$;
