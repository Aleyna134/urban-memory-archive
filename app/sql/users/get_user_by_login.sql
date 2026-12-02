-- feature: users
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: The user a login name refers to (username or email, case-insensitive), with the password hash.
--
-- Parameters
--   :login   what the user typed in the login form: a username or an email
--
-- Result: at most one row
--   user_id, username, email, role, is_active, created_at, password_hash
--
-- Matching uses lower() on both sides, the same expressions as the unique
-- indexes app_user_username_uq and app_user_email_uq. That is what makes
-- "Irmak" and "irmak" the same account, and it lets the planner answer each
-- side of the OR from its index. EXPLAIN shows a BitmapOr of index scans on
-- app_user_username_uq and app_user_email_uq when the table is large enough;
-- with a handful of users a sequential scan is cheaper and is chosen instead.
--
-- Inactive users are returned as well. The password is checked by the
-- application (werkzeug hash), and only then is is_active looked at, so a
-- deactivated account gets its own message instead of "wrong password".
--
-- A username may itself look like an email, so in theory one login string can
-- match one user's username and another user's email. Each index guarantees at
-- most one row per side; the ORDER BY prefers the username match and LIMIT 1
-- makes the answer deterministic.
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
