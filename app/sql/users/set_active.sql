-- feature: users
-- category: DML
-- description: Admin activates or deactivates a user; the last active admin cannot be deactivated.
--
-- Parameters
--   :user_id     the user to change
--   :is_active   true = activate, false = deactivate
--   :actor_id    the admin making the change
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
)
UPDATE app_user AS u
SET is_active = :is_active
FROM locked AS target
WHERE u.user_id = target.user_id
  AND target.user_id = :user_id
  AND target.is_active <> :is_active
  AND EXISTS (SELECT 1
              FROM locked AS actor
              WHERE actor.user_id = :actor_id
                AND actor.role = 'admin'
                AND actor.is_active)
  AND (   :is_active
       OR target.role <> 'admin'
       OR (SELECT count(*)
           FROM locked AS admins
           WHERE admins.role = 'admin'
             AND admins.is_active) > 1)
RETURNING u.user_id,
          u.username,
          u.is_active;
