-- 001_core.sql — extensions, users, reference data, places and their temporal history
-- Urban Memory Archive (CENG454). Design rationale: docs/SCHEMA_DECISIONS.md

CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- ---------------------------------------------------------------------------
-- Users and roles
-- ---------------------------------------------------------------------------
CREATE TABLE app_user (
    user_id       bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username      text        NOT NULL
                  CONSTRAINT app_user_username_check
                  CHECK (username <> '' AND username !~ '[\s@]'),
    email         text        NOT NULL
                  CONSTRAINT app_user_email_check
                  CHECK (email ~ '^[^@\s]+@[^@\s]+$'),
    password_hash text        NOT NULL,
    role          text        NOT NULL DEFAULT 'contributor'
                  CHECK (role IN ('contributor', 'curator', 'admin')),
    is_active     boolean     NOT NULL DEFAULT true,
    created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX app_user_username_uq ON app_user (lower(username));
CREATE UNIQUE INDEX app_user_email_uq    ON app_user (lower(email));

-- Raises unless the user exists, is active and holds one of the given roles.
CREATE FUNCTION assert_role(p_user_id bigint, VARIADIC p_roles text[])
RETURNS void
LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM app_user
        WHERE user_id = p_user_id AND is_active AND role = ANY (p_roles)
    ) THEN
        RAISE EXCEPTION 'user % is not allowed to do this (requires one of: %)',
            p_user_id, array_to_string(p_roles, ', ')
            USING ERRCODE = 'insufficient_privilege';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- Reference data
-- ---------------------------------------------------------------------------
CREATE TABLE neighbourhood (
    neighbourhood_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    district         text NOT NULL,          -- ilçe, e.g. Çankaya
    name             text NOT NULL,          -- mahalle / semt, e.g. Kızılay
    UNIQUE (district, name)
);

CREATE TABLE place_type (
    place_type_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    -- code is used to derive the subtype detail table name (see 004), so it is
    -- restricted to a safe identifier shape at the database level.
    code          text NOT NULL UNIQUE CHECK (code ~ '^[a-z][a-z0-9_]{1,30}$'),
    name          text NOT NULL CONSTRAINT place_type_name_check CHECK (btrim(name) <> ''),
    detail_table  name UNIQUE,               -- set by add_detail_field(), never by the app
    is_active     boolean NOT NULL DEFAULT true,
    -- The detail table name is executed as an identifier by the functions in
    -- 003 and 004, so it can only ever be the name derived from the code. This
    -- also fixes the code of a type once its detail table exists.
    CONSTRAINT place_type_detail_table_ck
        CHECK (detail_table IS NULL OR detail_table::text = 'place_detail_' || code)
);

-- ---------------------------------------------------------------------------
-- Temporal model: exact periods vs uncertain bounds
--
-- Every temporal row is in exactly one of two modes:
--   EXACT      valid_period is set ([start, end) or [start, ∞)); the four bound
--              columns are NULL.
--   UNCERTAIN  valid_period is NULL; the start lies in [start_earliest,
--              start_latest] and the end in [end_earliest, end_latest]. A NULL
--              bound means "unknown".
-- is_ongoing = true means "known not to have ended yet".
--
-- Two generated columns are derived from these and are what queries should use:
--   possible_period  the widest span in which the fact MAY have held
--   certain_period   the span in which the fact DEFINITELY held (may be empty)
--
-- The overlap constraints (EXCLUDE) are on certain_period: two names
-- (addresses, types) of one place conflict only where both are certain. For an
-- exact row that is its whole period; for an uncertain row it is the core
-- between its windows, and often empty, so rows that only possibly overlap are
-- always accepted. The constraints are deferrable so they are checked at the
-- end of a statement, and one UPDATE can move the boundary between two rows.
-- ---------------------------------------------------------------------------
CREATE FUNCTION fuzzy_ok(vp daterange, se date, sl date, ee date, el date, ongoing boolean)
RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE
        WHEN vp IS NOT NULL THEN
                se IS NULL AND sl IS NULL AND ee IS NULL AND el IS NULL
            AND NOT isempty(vp)
            AND NOT lower_inf(vp)
            AND ongoing = upper_inf(vp)
            -- 'infinity' is a legal date value but not a known date
            AND isfinite(lower(vp))
            AND (upper_inf(vp) OR isfinite(upper(vp)))
        ELSE
                coalesce(isfinite(se), true) AND coalesce(isfinite(sl), true)
            AND coalesce(isfinite(ee), true) AND coalesce(isfinite(el), true)
            AND (se IS NULL OR sl IS NULL OR se <= sl)
            AND (ee IS NULL OR el IS NULL OR ee <= el)
            AND (se IS NULL OR el IS NULL OR se <  el)
            AND (NOT ongoing OR (ee IS NULL AND el IS NULL))
            -- a fully pinned-down row is exact and must be stored as valid_period,
            -- so every fact has one representation
            AND NOT (    se IS NOT NULL AND sl IS NOT NULL AND se = sl
                     AND (ongoing OR (ee IS NOT NULL AND el IS NOT NULL AND ee = el)))
    END
$$;

CREATE FUNCTION fuzzy_possible(vp daterange, se date, el date)
RETURNS daterange
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE
        WHEN vp IS NOT NULL THEN vp
        WHEN se IS NOT NULL AND el IS NOT NULL AND se >= el THEN 'empty'::daterange
        ELSE daterange(se, el, '[)')
    END
$$;

CREATE FUNCTION fuzzy_certain(vp daterange, sl date, ee date, ongoing boolean)
RETURNS daterange
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE
        WHEN vp IS NOT NULL THEN vp
        WHEN sl IS NULL     THEN 'empty'::daterange
        WHEN ongoing        THEN daterange(sl, NULL, '[)')
        WHEN ee IS NULL     THEN 'empty'::daterange
        WHEN sl < ee        THEN daterange(sl, ee, '[)')
        ELSE 'empty'::daterange
    END
$$;

-- ---------------------------------------------------------------------------
-- Place. The temporal columns on place itself describe its lifetime
-- (opened .. closed). All-NULL bounds = lifetime unknown.
-- ---------------------------------------------------------------------------
CREATE TABLE place (
    place_id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    status          text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'merged')),
    merged_into_id  bigint REFERENCES place (place_id),
    review_status   text NOT NULL DEFAULT 'pending'
                    CHECK (review_status IN ('pending', 'approved', 'rejected')),
    reviewed_by     bigint REFERENCES app_user (user_id),
    reviewed_at     timestamptz,
    description     text,
    created_by      bigint REFERENCES app_user (user_id),
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),

    valid_period    daterange,
    start_earliest  date,
    start_latest    date,
    end_earliest    date,
    end_latest      date,
    is_ongoing      boolean NOT NULL DEFAULT false,
    possible_period daterange GENERATED ALWAYS AS
                    (fuzzy_possible(valid_period, start_earliest, end_latest)) STORED,
    certain_period  daterange GENERATED ALWAYS AS
                    (fuzzy_certain(valid_period, start_latest, end_earliest, is_ongoing)) STORED,

    CONSTRAINT place_lifetime_ck CHECK
        (fuzzy_ok(valid_period, start_earliest, start_latest, end_earliest, end_latest, is_ongoing)),
    CONSTRAINT place_merge_state_ck CHECK ((status = 'merged') = (merged_into_id IS NOT NULL)),
    CONSTRAINT place_not_self_merged_ck CHECK (merged_into_id <> place_id),
    CONSTRAINT place_review_state_ck CHECK ((review_status = 'pending') = (reviewed_by IS NULL))
);
CREATE INDEX place_merged_into_idx ON place (merged_into_id) WHERE merged_into_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- Name history. is_primary = false marks an alias: a name used alongside the
-- primary one (also where conflicting names land after a merge). The overlap
-- constraint applies only to primary names.
-- ---------------------------------------------------------------------------
CREATE TABLE place_name (
    place_name_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    place_id        bigint NOT NULL REFERENCES place (place_id) ON DELETE CASCADE,
    name            text   NOT NULL CHECK (btrim(name) <> ''),
    is_primary      boolean NOT NULL DEFAULT true,
    created_by      bigint REFERENCES app_user (user_id),
    created_at      timestamptz NOT NULL DEFAULT now(),

    valid_period    daterange,
    start_earliest  date,
    start_latest    date,
    end_earliest    date,
    end_latest      date,
    is_ongoing      boolean NOT NULL DEFAULT false,
    possible_period daterange GENERATED ALWAYS AS
                    (fuzzy_possible(valid_period, start_earliest, end_latest)) STORED,
    certain_period  daterange GENERATED ALWAYS AS
                    (fuzzy_certain(valid_period, start_latest, end_earliest, is_ongoing)) STORED,

    CONSTRAINT place_name_period_ck CHECK
        (fuzzy_ok(valid_period, start_earliest, start_latest, end_earliest, end_latest, is_ongoing)),
    CONSTRAINT place_name_no_overlap EXCLUDE USING gist
        (place_id WITH =, certain_period WITH &&)
        WHERE (is_primary)
        DEFERRABLE INITIALLY IMMEDIATE
);
CREATE INDEX place_name_place_idx ON place_name (place_id);

-- ---------------------------------------------------------------------------
-- Address history. Coordinates live here because a place can move.
-- ---------------------------------------------------------------------------
CREATE TABLE place_address (
    place_address_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    place_id         bigint NOT NULL REFERENCES place (place_id) ON DELETE CASCADE,
    address_text     text,
    neighbourhood_id bigint NOT NULL REFERENCES neighbourhood (neighbourhood_id),
    latitude         double precision NOT NULL CHECK (latitude  BETWEEN  -90 AND  90),
    longitude        double precision NOT NULL CHECK (longitude BETWEEN -180 AND 180),
    created_by       bigint REFERENCES app_user (user_id),
    created_at       timestamptz NOT NULL DEFAULT now(),

    valid_period    daterange,
    start_earliest  date,
    start_latest    date,
    end_earliest    date,
    end_latest      date,
    is_ongoing      boolean NOT NULL DEFAULT false,
    possible_period daterange GENERATED ALWAYS AS
                    (fuzzy_possible(valid_period, start_earliest, end_latest)) STORED,
    certain_period  daterange GENERATED ALWAYS AS
                    (fuzzy_certain(valid_period, start_latest, end_earliest, is_ongoing)) STORED,

    CONSTRAINT place_address_period_ck CHECK
        (fuzzy_ok(valid_period, start_earliest, start_latest, end_earliest, end_latest, is_ongoing)),
    CONSTRAINT place_address_no_overlap EXCLUDE USING gist
        (place_id WITH =, certain_period WITH &&)
        DEFERRABLE INITIALLY IMMEDIATE
);
CREATE INDEX place_address_place_idx ON place_address (place_id);

-- ---------------------------------------------------------------------------
-- Type history (a cinema that became a shopping arcade).
-- ---------------------------------------------------------------------------
CREATE TABLE place_type_assignment (
    place_type_assignment_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    place_id        bigint NOT NULL REFERENCES place (place_id) ON DELETE CASCADE,
    place_type_id   bigint NOT NULL REFERENCES place_type (place_type_id),
    created_by      bigint REFERENCES app_user (user_id),
    created_at      timestamptz NOT NULL DEFAULT now(),

    valid_period    daterange,
    start_earliest  date,
    start_latest    date,
    end_earliest    date,
    end_latest      date,
    is_ongoing      boolean NOT NULL DEFAULT false,
    possible_period daterange GENERATED ALWAYS AS
                    (fuzzy_possible(valid_period, start_earliest, end_latest)) STORED,
    certain_period  daterange GENERATED ALWAYS AS
                    (fuzzy_certain(valid_period, start_latest, end_earliest, is_ongoing)) STORED,

    CONSTRAINT place_type_assignment_period_ck CHECK
        (fuzzy_ok(valid_period, start_earliest, start_latest, end_earliest, end_latest, is_ongoing)),
    CONSTRAINT place_type_assignment_no_overlap EXCLUDE USING gist
        (place_id WITH =, certain_period WITH &&)
        DEFERRABLE INITIALLY IMMEDIATE
);
CREATE INDEX place_type_assignment_place_idx ON place_type_assignment (place_id);

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
CREATE FUNCTION trg_place_touch() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;
CREATE TRIGGER place_touch BEFORE UPDATE ON place
    FOR EACH ROW EXECUTE FUNCTION trg_place_touch();

-- A merged place is frozen: nothing new may be attached to it. Reused by every
-- table that carries a place_id (history tables here, link tables in 002).
CREATE FUNCTION trg_reject_merged_place() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    -- FOR KEY SHARE is the lock the foreign-key check takes anyway. It makes this
    -- statement wait for a merge that is in progress on the place and then see
    -- the committed status, instead of reading 'active' from before the merge.
    IF (SELECT status FROM place WHERE place_id = NEW.place_id FOR KEY SHARE) = 'merged' THEN
        RAISE EXCEPTION 'place % has been merged into another place and is frozen', NEW.place_id
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER place_name_reject_merged BEFORE INSERT OR UPDATE ON place_name
    FOR EACH ROW EXECUTE FUNCTION trg_reject_merged_place();
CREATE TRIGGER place_address_reject_merged BEFORE INSERT OR UPDATE ON place_address
    FOR EACH ROW EXECUTE FUNCTION trg_reject_merged_place();
CREATE TRIGGER place_type_assignment_reject_merged BEFORE INSERT OR UPDATE ON place_type_assignment
    FOR EACH ROW EXECUTE FUNCTION trg_reject_merged_place();

-- ---------------------------------------------------------------------------
-- Name comparison key. Names are compared (search, duplicate detection) by
-- this key rather than by the raw text, so that "KIZILAY", "kizilay" and
-- "Kızılay" are the same word: lower() alone does not pair I with ı or İ with
-- i, and people often type Turkish names without their marks. Immutable, so it
-- can be indexed (the admin-managed trigram index in 004 is built on it).
-- ---------------------------------------------------------------------------
CREATE FUNCTION search_key(p_text text)
RETURNS text
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
    SELECT lower(translate(p_text, 'İIıÇçŞşĞğÜüÖöÂâÎîÛû', 'iiiccssgguuooaaiiuu'))
$$;

-- ---------------------------------------------------------------------------
-- Geography: hand-written haversine distance in kilometres
-- ---------------------------------------------------------------------------
CREATE FUNCTION haversine_km(lat1 double precision, lon1 double precision,
                             lat2 double precision, lon2 double precision)
RETURNS double precision
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
    SELECT 2 * 6371.0088 * asin(sqrt(least(1.0,
               power(sin(radians(lat2 - lat1) / 2), 2)
             + cos(radians(lat1)) * cos(radians(lat2))
             * power(sin(radians(lon2 - lon1) / 2), 2))))
$$;

-- ---------------------------------------------------------------------------
-- place_current: one row per place with its most recent primary name, address
-- and type. "Most recent" = known to be still in use first, then no known end,
-- then the latest possible end.
-- ---------------------------------------------------------------------------
CREATE VIEW place_current AS
SELECT p.place_id,
       p.status,
       p.review_status,
       p.description,
       n.name,
       a.address_text,
       a.neighbourhood_id,
       a.latitude,
       a.longitude,
       t.place_type_id,
       p.is_ongoing,
       p.possible_period,
       p.certain_period
FROM place p
LEFT JOIN LATERAL (
    SELECT pn.name
    FROM place_name pn
    WHERE pn.place_id = p.place_id AND pn.is_primary
    ORDER BY pn.is_ongoing DESC,
             upper_inf(pn.possible_period) DESC,
             upper(pn.possible_period) DESC NULLS LAST,
             lower(pn.possible_period) DESC NULLS LAST,
             pn.place_name_id DESC
    LIMIT 1
) n ON true
LEFT JOIN LATERAL (
    SELECT pa.address_text, pa.neighbourhood_id, pa.latitude, pa.longitude
    FROM place_address pa
    WHERE pa.place_id = p.place_id
    ORDER BY pa.is_ongoing DESC,
             upper_inf(pa.possible_period) DESC,
             upper(pa.possible_period) DESC NULLS LAST,
             lower(pa.possible_period) DESC NULLS LAST,
             pa.place_address_id DESC
    LIMIT 1
) a ON true
LEFT JOIN LATERAL (
    SELECT pta.place_type_id
    FROM place_type_assignment pta
    WHERE pta.place_id = p.place_id
    ORDER BY pta.is_ongoing DESC,
             upper_inf(pta.possible_period) DESC,
             upper(pta.possible_period) DESC NULLS LAST,
             lower(pta.possible_period) DESC NULLS LAST,
             pta.place_type_assignment_id DESC
    LIMIT 1
) t ON true;
