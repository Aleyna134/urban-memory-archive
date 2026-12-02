-- feature: users
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: One user by id, without the password hash; read on every request to load the logged-in user.
--
-- Parameters
--   :user_id   the id stored in the session
--
-- Result: at most one row
--   user_id, username, email, role, is_active, created_at
--
-- Inactive users are returned too, with is_active = false, so the caller can
-- end the session of an account that was deactivated while logged in.
-- password_hash is left out on purpose: this row is placed in the request
-- context and templates, which never need the hash.
SELECT user_id,
       username,
       email,
       role,
       is_active,
       created_at
FROM app_user
WHERE user_id = :user_id;
