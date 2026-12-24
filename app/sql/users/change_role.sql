-- feature: users
-- category: DML
-- description: Admin changes a user's role and logs it in one statement; the last active admin cannot be demoted.
--
-- Parameters
--   :user_id    the user whose role changes
--   :new_role   'contributor', 'curator' or 'admin'
--   :actor_id   the admin making the change
WITH locked AS (
    SELECT user_id,
           username,
           role,
           is_active
    FROM app_user
    WHERE (role = 'admin' AND is_active)
       OR user_id = :user_id
    ORDER BY user_id
    FOR UPDATE
),
changed AS (
    UPDATE app_user AS u
    SET role = :new_role
    FROM locked AS target
    WHERE u.user_id = target.user_id
      AND target.user_id = :user_id
      AND target.role <> :new_role
      AND EXISTS (SELECT 1
                  FROM locked AS actor
                  WHERE actor.user_id = :actor_id
                    AND actor.role = 'admin'
                    AND actor.is_active)
      AND (   target.role <> 'admin'
           OR NOT target.is_active
           OR (SELECT count(*)
               FROM locked AS admins
               WHERE admins.role = 'admin'
                 AND admins.is_active) > 1)
    RETURNING u.user_id,
              u.username,
              target.role AS old_role,
              u.role      AS new_role
),
logged AS (
    INSERT INTO moderation_log (actor_id, action, target_kind, target_id, note)
    SELECT :actor_id, 'role_changed', 'user', changed.user_id,
           changed.old_role || ' -> ' || changed.new_role
    FROM changed
)
SELECT user_id,
       username,
       old_role,
       new_role
FROM changed;
