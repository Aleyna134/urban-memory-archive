-- feature: duplicates
-- category: DML
-- description: Record that two places are not the same place and log it, in one statement; only an active curator or admin can.
--
-- Parameters
--   :place_a_id, :place_b_id   the two places, in either order
--   :actor_id                  the user deciding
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
