-- feature: users
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Number of active admins; lets the admin page explain why a role change or deactivation was refused.
--
-- Parameters: none
--
-- Result: one row
--   active_admins
--
-- Read only to word a message. The rule itself ("the last active admin cannot
-- be demoted or deactivated") is enforced inside users/change_role and
-- users/set_active, which lock the admin rows; this count is not used to
-- decide anything.
SELECT count(*) AS active_admins
FROM app_user
WHERE role = 'admin'
  AND is_active;
