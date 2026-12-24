-- feature: users
-- category: DQL
-- description: Number of active admins; lets the admin page explain why a role change or deactivation was refused.
--
-- Parameters: none
SELECT count(*) AS active_admins
FROM app_user
WHERE role = 'admin'
  AND is_active;
