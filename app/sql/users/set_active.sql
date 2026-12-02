-- feature: users
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Admin activates or deactivates a user; the last active admin cannot be deactivated.
--
-- Parameters
--   :user_id     the user to change
--   :is_active   true = activate, false = deactivate
--   :actor_id    the admin making the change
--
-- Result: one row when the flag was changed, no row when nothing changed
--   user_id, username, is_active
--
-- No row is returned (and nothing is written) when
--   the actor is not an active admin,
--   the user does not exist,
--   the user already has that is_active value,
--   the user is the last active admin and :is_active is false.
--
-- A deactivated user keeps their rows and their role; they can no longer log
-- in, and an open session ends at the next request (users/get_user_by_id
-- returns is_active = false). Neither activation nor deactivation is written to
-- moderation_log: this statement inserts no log row, no trigger on app_user
-- writes one, and the log's action list has no entry for either change.
--
-- Concurrency: the same pattern as users/change_role. "locked" locks every
-- active admin plus the target user with FOR UPDATE in user_id order, and the
-- admin count and actor check are read from those locked rows. Under READ
-- COMMITTED a statement that had to wait for the lock re-checks the locked
-- rows in their committed state, so two admins deactivating each other at the
-- same time cannot both succeed: the second one finds that its actor is no
-- longer active and that only one active admin is left, and changes nothing.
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
  -- the actor must be an active admin
  AND EXISTS (SELECT 1
              FROM locked AS actor
              WHERE actor.user_id = :actor_id
                AND actor.role = 'admin'
                AND actor.is_active)
  -- an admin may be deactivated only while another active admin remains
  AND (   :is_active
       OR target.role <> 'admin'
       OR (SELECT count(*)
           FROM locked AS admins
           WHERE admins.role = 'admin'
             AND admins.is_active) > 1)
RETURNING u.user_id,
          u.username,
          u.is_active;
