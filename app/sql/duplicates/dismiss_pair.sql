-- feature: duplicates
-- owner: Yildiz
-- category: DML
-- author: agent
-- description: Record that two places are not the same place and log it, in one statement; only an active curator or admin can.
--
-- Parameters
--   :place_a_id, :place_b_id   the two places, in either order
--   :actor_id                  the user deciding
--
-- Result: one row when the dismissal was recorded; no row when :actor_id is
-- not an active curator or admin (nothing is written then)
--   place_a_id, place_b_id     the pair as stored, smaller id first
--   dismissed_by, dismissed_at
--   log_id                     the moderation_log row written for it
--
-- Refused by the database
--   the same pair again                UniqueViolation (primary key of
--                                      duplicate_dismissal), whichever order
--                                      the ids are given in
--   a merged place                     CheckViolation (trigger
--                                      duplicate_dismissal_reject_merged)
--   both ids the same                  CheckViolation
--                                      (duplicate_dismissal_order_ck)
--   an id that does not exist          ForeignKeyViolation
--
-- One statement, three steps, as data-modifying CTEs
--   allowed_actor  the actor's row if the actor is active and a curator or
--                  admin, otherwise nothing.
--   dismissal      INSERT ... SELECT FROM allowed_actor: with no allowed actor
--                  the SELECT has no row and nothing is inserted. least() and
--                  greatest() store the smaller id first, as the table's CHECK
--                  requires, whatever order the parameters come in.
--   logged         INSERT ... SELECT FROM dismissal: one log row for each
--                  inserted dismissal, so a dismissal is logged exactly once
--                  and nothing is logged when nothing was inserted. target_id
--                  is the smaller place id; the note names both.
-- All steps belong to one statement, hence one transaction: if the insert
-- fails, no log row is left behind, and the other way round.
WITH allowed_actor AS (
    SELECT user_id
    FROM app_user
    WHERE user_id = :actor_id
      AND is_active
      AND role IN ('curator', 'admin')
),
dismissal AS (
    INSERT INTO duplicate_dismissal (place_a_id, place_b_id, dismissed_by)
    SELECT least(:place_a_id::bigint, :place_b_id::bigint),
           greatest(:place_a_id::bigint, :place_b_id::bigint),
           aa.user_id
    FROM allowed_actor AS aa
    RETURNING place_a_id, place_b_id, dismissed_by, dismissed_at
),
logged AS (
    INSERT INTO moderation_log (actor_id, action, target_kind, target_id, note)
    SELECT d.dismissed_by,
           'duplicate_dismissed',
           'place',
           d.place_a_id,
           format('places %s and %s are not the same place', d.place_a_id, d.place_b_id)
    FROM dismissal AS d
    RETURNING log_id
)
SELECT d.place_a_id,
       d.place_b_id,
       d.dismissed_by,
       d.dismissed_at,
       l.log_id
FROM dismissal AS d
CROSS JOIN logged AS l;
