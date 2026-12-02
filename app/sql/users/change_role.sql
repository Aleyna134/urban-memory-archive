-- feature: users
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Admin changes a user's role and logs it in one statement; the last active admin cannot be demoted.
--
-- Parameters
--   :user_id    the user whose role changes
--   :new_role   'contributor', 'curator' or 'admin'
--   :actor_id   the admin making the change
--
-- Result: one row when the role was changed, no row when nothing changed
--   user_id, username, old_role, new_role
--
-- No row is returned (and nothing is written) when
--   the actor is not an active admin,
--   the user does not exist,
--   the user already has :new_role,
--   the user is the last active admin and :new_role is not 'admin'.
-- A :new_role outside the allowed list fails with a CheckViolation from the
-- role CHECK on app_user.
--
-- How it is written
--
-- locked: reads every active admin plus the target user, and locks those rows
-- with FOR UPDATE in user_id order. The admin count, the actor check and the
-- target's old role are all read from these locked rows.
--
-- changed: the UPDATE. Its WHERE carries every rule, so a refused change
-- simply updates no row. old_role comes from "locked", because RETURNING on an
-- UPDATE only sees the new values.
--
-- logged: a data-modifying CTE that writes the role_changed entry for exactly
-- the rows "changed" returned. Both are parts of one statement, so either both
-- happen or neither does, with or without an explicit transaction around it.
--
-- Why the lock matters (READ COMMITTED, the PostgreSQL default)
--
-- Two admins A and B, each demoting the other at the same moment. Without
-- locks both statements would count two admins, both would succeed, and no
-- admin would remain. With the lock:
--   1. The first statement locks A and B, counts 2, demotes B and commits.
--   2. The second statement was waiting for the lock on A. When it gets the
--      lock, PostgreSQL re-reads each locked row in its committed version and
--      re-checks the WHERE of "locked". B is no longer an admin, so B drops out:
--      only A is left, the actor B is not an admin any more, and the count is 1.
--      The second UPDATE matches nothing and returns no row.
-- Rows are locked in user_id order (EXPLAIN shows LockRows above the Sort, so
-- the lock is taken after sorting), so two such statements always ask for the
-- locks in the same order and cannot deadlock. A user promoted to admin after this statement started is
-- not seen and not counted; that can only make the count smaller, so the rule
-- may refuse a change it could have allowed, never allow one it must refuse.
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
      -- the actor must be an active admin
      AND EXISTS (SELECT 1
                  FROM locked AS actor
                  WHERE actor.user_id = :actor_id
                    AND actor.role = 'admin'
                    AND actor.is_active)
      -- an active admin may lose the role only while another active admin remains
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
