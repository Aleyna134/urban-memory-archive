-- 002_contributions.sql — submissions, moderation, partitioned log, collections

-- ---------------------------------------------------------------------------
-- Moderation log: range-partitioned by year on logged_at. A log year is the
-- calendar year in Ankara, so the boundaries name the Europe/Istanbul zone.
-- There is deliberately no DEFAULT partition; see docs/SCHEMA_DECISIONS.md §7.
-- ---------------------------------------------------------------------------
CREATE TABLE moderation_log (
    log_id      bigint GENERATED ALWAYS AS IDENTITY,
    logged_at   timestamptz NOT NULL DEFAULT now(),
    actor_id    bigint REFERENCES app_user (user_id),
    action      text NOT NULL CHECK (action IN (
                    'submission_approved', 'submission_rejected',
                    'place_approved', 'place_rejected',
                    'places_merged', 'duplicate_dismissed',
                    'role_changed', 'collection_published', 'collection_unpublished',
                    'detail_field_added', 'report_view_published', 'report_view_dropped',
                    'report_view_refreshed', 'index_created', 'index_dropped',
                    'partition_created', 'partition_detached')),
    target_kind text NOT NULL CHECK (target_kind IN (
                    'submission', 'place', 'user', 'collection', 'place_type', 'system')),
    target_id   bigint,
    note        text,
    PRIMARY KEY (log_id, logged_at)
) PARTITION BY RANGE (logged_at);

CREATE TABLE moderation_log_2025 PARTITION OF moderation_log
    FOR VALUES FROM ('2025-01-01 00:00:00 Europe/Istanbul') TO ('2026-01-01 00:00:00 Europe/Istanbul');
CREATE TABLE moderation_log_2026 PARTITION OF moderation_log
    FOR VALUES FROM ('2026-01-01 00:00:00 Europe/Istanbul') TO ('2027-01-01 00:00:00 Europe/Istanbul');
CREATE TABLE moderation_log_2027 PARTITION OF moderation_log
    FOR VALUES FROM ('2027-01-01 00:00:00 Europe/Istanbul') TO ('2028-01-01 00:00:00 Europe/Istanbul');

CREATE INDEX moderation_log_target_idx ON moderation_log (target_kind, target_id);

-- ---------------------------------------------------------------------------
-- Review workflow, shared by place and submission (the place table is defined
-- in 001): a row is created pending, is decided once by an active curator or
-- admin, and its review record cannot be altered afterwards.
-- ---------------------------------------------------------------------------
CREATE FUNCTION trg_review_before() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_old text;
    v_new text;
BEGIN
    IF TG_TABLE_NAME = 'place' THEN
        v_new := NEW.review_status;
    ELSE
        v_new := NEW.status;
    END IF;

    IF TG_OP = 'INSERT' THEN
        IF v_new <> 'pending' OR NEW.reviewed_by IS NOT NULL OR NEW.reviewed_at IS NOT NULL THEN
            RAISE EXCEPTION 'a new % is created pending and is reviewed afterwards', TG_TABLE_NAME
                USING ERRCODE = 'check_violation';
        END IF;
        RETURN NEW;
    END IF;

    IF TG_TABLE_NAME = 'place' THEN
        v_old := OLD.review_status;
    ELSE
        v_old := OLD.status;
    END IF;

    IF v_old <> 'pending' THEN
        IF v_new IS DISTINCT FROM v_old THEN
            RAISE EXCEPTION '% was already reviewed (%); a decision cannot be changed',
                TG_TABLE_NAME, v_old USING ERRCODE = 'check_violation';
        END IF;
        -- review_note exists on submission only, hence the jsonb lookup
        IF NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by
           OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
           OR (to_jsonb(NEW) -> 'review_note') IS DISTINCT FROM (to_jsonb(OLD) -> 'review_note') THEN
            RAISE EXCEPTION 'the review record of a % cannot be changed after the decision', TG_TABLE_NAME
                USING ERRCODE = 'check_violation';
        END IF;
    ELSIF v_new <> 'pending' THEN
        IF NEW.reviewed_by IS NULL THEN
            RAISE EXCEPTION 'reviewed_by must be set when a % is reviewed', TG_TABLE_NAME
                USING ERRCODE = 'not_null_violation';
        END IF;
        PERFORM assert_role(NEW.reviewed_by, 'curator', 'admin');
        NEW.reviewed_at := now();
    ELSE
        NEW.reviewed_at := NULL;
    END IF;
    RETURN NEW;
END;
$$;

-- A statement that sets the status of an already decided row is refused even
-- when it repeats the same decision: a decision is taken once.
CREATE FUNCTION trg_review_once() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION '% was already reviewed; a decision cannot be made twice', TG_TABLE_NAME
        USING ERRCODE = 'check_violation';
END;
$$;

CREATE FUNCTION trg_place_review_after() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO moderation_log (actor_id, action, target_kind, target_id)
    VALUES (NEW.reviewed_by, 'place_' || NEW.review_status, 'place', NEW.place_id);
    RETURN NULL;
END;
$$;

CREATE TRIGGER place_review_before BEFORE INSERT OR UPDATE ON place
    FOR EACH ROW EXECUTE FUNCTION trg_review_before();
CREATE TRIGGER place_review_once BEFORE UPDATE OF review_status ON place
    FOR EACH ROW WHEN (OLD.review_status <> 'pending')
    EXECUTE FUNCTION trg_review_once();
CREATE TRIGGER place_review_after AFTER UPDATE OF review_status ON place
    FOR EACH ROW WHEN (OLD.review_status IS DISTINCT FROM NEW.review_status)
    EXECUTE FUNCTION trg_place_review_after();

-- ---------------------------------------------------------------------------
-- Submissions: memories and sources
-- ---------------------------------------------------------------------------
CREATE TABLE submission (
    submission_id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    submitted_by         bigint NOT NULL REFERENCES app_user (user_id),
    kind                 text NOT NULL CHECK (kind IN
                         ('memory', 'oral_account', 'photo', 'document', 'newspaper_clipping')),
    title                text NOT NULL CHECK (btrim(title) <> ''),
    body                 text,
    file_path            text,          -- relative path of an uploaded file, if any
    -- when the memory/source itself dates from (may be uncertain)
    source_date_earliest date,
    source_date_latest   date,
    status               text NOT NULL DEFAULT 'pending'
                         CHECK (status IN ('pending', 'approved', 'rejected')),
    submitted_at         timestamptz NOT NULL DEFAULT now(),
    reviewed_by          bigint REFERENCES app_user (user_id),
    reviewed_at          timestamptz,
    review_note          text,

    CONSTRAINT submission_has_content_ck CHECK
        (nullif(btrim(body), '') IS NOT NULL OR nullif(btrim(file_path), '') IS NOT NULL),
    CONSTRAINT submission_source_date_ck CHECK
        (source_date_earliest IS NULL OR source_date_latest IS NULL
         OR source_date_earliest <= source_date_latest),
    CONSTRAINT submission_review_state_ck CHECK ((status = 'pending') = (reviewed_by IS NULL))
);
CREATE INDEX submission_submitted_by_idx ON submission (submitted_by);

CREATE FUNCTION trg_submission_review_after() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO moderation_log (actor_id, action, target_kind, target_id, note)
    VALUES (NEW.reviewed_by, 'submission_' || NEW.status, 'submission',
            NEW.submission_id, NEW.review_note);
    RETURN NULL;
END;
$$;

CREATE TRIGGER submission_review_before BEFORE INSERT OR UPDATE ON submission
    FOR EACH ROW EXECUTE FUNCTION trg_review_before();
CREATE TRIGGER submission_review_once BEFORE UPDATE OF status ON submission
    FOR EACH ROW WHEN (OLD.status <> 'pending')
    EXECUTE FUNCTION trg_review_once();
CREATE TRIGGER submission_review_after AFTER UPDATE OF status ON submission
    FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
    EXECUTE FUNCTION trg_submission_review_after();

CREATE TABLE submission_place (
    submission_id bigint NOT NULL REFERENCES submission (submission_id) ON DELETE CASCADE,
    place_id      bigint NOT NULL REFERENCES place (place_id),
    PRIMARY KEY (submission_id, place_id)
);
CREATE INDEX submission_place_place_idx ON submission_place (place_id);
CREATE TRIGGER submission_place_reject_merged BEFORE INSERT OR UPDATE ON submission_place
    FOR EACH ROW EXECUTE FUNCTION trg_reject_merged_place();

-- A rejected place is not part of the archive, so nothing new is attached to
-- it: no memory or source, and (below) no collection entry. Links made while
-- the place was still pending stay; they are simply never shown publicly.
CREATE FUNCTION trg_reject_rejected_place() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF (SELECT review_status FROM place WHERE place_id = NEW.place_id FOR KEY SHARE) = 'rejected' THEN
        RAISE EXCEPTION 'place % was rejected and cannot be linked', NEW.place_id
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER submission_place_reject_rejected BEFORE INSERT OR UPDATE OF place_id ON submission_place
    FOR EACH ROW EXECUTE FUNCTION trg_reject_rejected_place();

-- ---------------------------------------------------------------------------
-- Collections
-- ---------------------------------------------------------------------------
CREATE TABLE collection (
    collection_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    title         text NOT NULL CHECK (btrim(title) <> ''),
    description   text,
    created_by    bigint NOT NULL REFERENCES app_user (user_id),
    created_at    timestamptz NOT NULL DEFAULT now(),
    is_published  boolean NOT NULL DEFAULT false,
    published_at  timestamptz,
    CONSTRAINT collection_publish_state_ck CHECK (is_published = (published_at IS NOT NULL))
);

CREATE TABLE collection_place (
    collection_id bigint NOT NULL REFERENCES collection (collection_id) ON DELETE CASCADE,
    place_id      bigint NOT NULL REFERENCES place (place_id),
    added_by      bigint REFERENCES app_user (user_id),
    added_at      timestamptz NOT NULL DEFAULT now(),
    note          text,
    PRIMARY KEY (collection_id, place_id)
);
CREATE INDEX collection_place_place_idx ON collection_place (place_id);
CREATE TRIGGER collection_place_reject_merged BEFORE INSERT OR UPDATE ON collection_place
    FOR EACH ROW EXECUTE FUNCTION trg_reject_merged_place();
CREATE TRIGGER collection_place_reject_rejected BEFORE INSERT OR UPDATE OF place_id ON collection_place
    FOR EACH ROW EXECUTE FUNCTION trg_reject_rejected_place();
