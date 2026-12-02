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
-- merge_places(source, target, actor, note) -> merge_id
--
-- Folds the source place into the target. A function body runs inside the
-- caller's transaction, so either every step below happens or none does; the
-- application additionally issues it inside an explicit BEGIN/COMMIT.
--
-- Conflict rules (see docs/SCHEMA_DECISIONS.md §5):
--   names      identical rows are dropped; an exact primary name that overlaps
--              one of the target's is kept but demoted to an alias
--   addresses  identical rows are dropped; an exact row that overlaps one of
--   / types    the target's is dropped (the target is canonical). Everything
--              dropped is still in place_merge.source_snapshot.
--   links      submissions and collections are re-pointed, duplicates removed
--   details    a subtype detail row moves only if the target has none
-- ---------------------------------------------------------------------------
CREATE FUNCTION merge_places(p_source bigint, p_target bigint, p_actor bigint, p_note text DEFAULT NULL)
RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
    v_locked   int;
    v_snapshot jsonb;
    v_merge_id bigint;
    v_tbl      name;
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
        'collection_ids', (SELECT coalesce(jsonb_agg(x.collection_id ORDER BY x.collection_id), '[]')
                           FROM collection_place x WHERE x.place_id = p_source))
    INTO v_snapshot
    FROM place p WHERE p.place_id = p_source;

    -- names -----------------------------------------------------------------
    DELETE FROM place_name s
    WHERE s.place_id = p_source
      AND EXISTS (SELECT 1 FROM place_name t
                  WHERE t.place_id = p_target
                    AND lower(t.name) = lower(s.name)
                    AND ROW(t.valid_period, t.start_earliest, t.start_latest,
                            t.end_earliest, t.end_latest, t.is_ongoing)
                        IS NOT DISTINCT FROM
                        ROW(s.valid_period, s.start_earliest, s.start_latest,
                            s.end_earliest, s.end_latest, s.is_ongoing));

    UPDATE place_name s
    SET is_primary = false
    WHERE s.place_id = p_source
      AND s.is_primary
      AND s.valid_period IS NOT NULL
      AND EXISTS (SELECT 1 FROM place_name t
                  WHERE t.place_id = p_target AND t.is_primary
                    AND t.valid_period && s.valid_period);

    UPDATE place_name SET place_id = p_target WHERE place_id = p_source;

    -- addresses -------------------------------------------------------------
    DELETE FROM place_address s
    WHERE s.place_id = p_source
      AND EXISTS (SELECT 1 FROM place_address t
                  WHERE t.place_id = p_target
                    AND (   t.valid_period && s.valid_period
                         OR (    t.neighbourhood_id = s.neighbourhood_id
                             AND t.latitude = s.latitude AND t.longitude = s.longitude
                             AND ROW(t.valid_period, t.start_earliest, t.start_latest,
                                     t.end_earliest, t.end_latest, t.is_ongoing)
                                 IS NOT DISTINCT FROM
                                 ROW(s.valid_period, s.start_earliest, s.start_latest,
                                     s.end_earliest, s.end_latest, s.is_ongoing))));

    UPDATE place_address SET place_id = p_target WHERE place_id = p_source;

    -- types -----------------------------------------------------------------
    DELETE FROM place_type_assignment s
    WHERE s.place_id = p_source
      AND EXISTS (SELECT 1 FROM place_type_assignment t
                  WHERE t.place_id = p_target
                    AND (   t.valid_period && s.valid_period
                         OR (    t.place_type_id = s.place_type_id
                             AND ROW(t.valid_period, t.start_earliest, t.start_latest,
                                     t.end_earliest, t.end_latest, t.is_ongoing)
                                 IS NOT DISTINCT FROM
                                 ROW(s.valid_period, s.start_earliest, s.start_latest,
                                     s.end_earliest, s.end_latest, s.is_ongoing))));

    UPDATE place_type_assignment SET place_id = p_target WHERE place_id = p_source;

    -- links -----------------------------------------------------------------
    DELETE FROM submission_place s
    WHERE s.place_id = p_source
      AND EXISTS (SELECT 1 FROM submission_place t
                  WHERE t.place_id = p_target AND t.submission_id = s.submission_id);
    UPDATE submission_place SET place_id = p_target WHERE place_id = p_source;

    DELETE FROM collection_place s
    WHERE s.place_id = p_source
      AND EXISTS (SELECT 1 FROM collection_place t
                  WHERE t.place_id = p_target AND t.collection_id = s.collection_id);
    UPDATE collection_place SET place_id = p_target WHERE place_id = p_source;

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

    -- lifetime: the target keeps its own unless it knows nothing at all -------
    UPDATE place t
    SET valid_period   = s.valid_period,
        start_earliest = s.start_earliest,
        start_latest   = s.start_latest,
        end_earliest   = s.end_earliest,
        end_latest     = s.end_latest,
        is_ongoing     = s.is_ongoing
    FROM place s
    WHERE t.place_id = p_target AND s.place_id = p_source
      AND t.valid_period IS NULL AND NOT t.is_ongoing
      AND t.start_earliest IS NULL AND t.start_latest IS NULL
      AND t.end_earliest IS NULL AND t.end_latest IS NULL;

    -- retire the source; keep earlier merge chains flat ------------------------
    UPDATE place SET merged_into_id = p_target WHERE merged_into_id = p_source;
    UPDATE place SET status = 'merged', merged_into_id = p_target WHERE place_id = p_source;

    INSERT INTO place_merge (source_place_id, target_place_id, merged_by, note, source_snapshot)
    VALUES (p_source, p_target, p_actor, p_note, v_snapshot)
    RETURNING merge_id INTO v_merge_id;

    INSERT INTO moderation_log (actor_id, action, target_kind, target_id, note)
    VALUES (p_actor, 'places_merged', 'place', p_target,
            format('place %s merged into place %s (merge %s)', p_source, p_target, v_merge_id));

    RETURN v_merge_id;
END;
$$;
