-- feature: users
-- category: DQL
-- description: The user a login name refers to (username or email, case-insensitive), with the password hash.
--
-- Parameters
--   :login   what the user typed in the login form: a username or an email
SELECT user_id,
       username,
       email,
       role,
       is_active,
       created_at,
       password_hash
FROM app_user
WHERE lower(username) = lower(:login)
   OR lower(email)    = lower(:login)
ORDER BY (lower(username) = lower(:login)) DESC
LIMIT 1;
