-- feature: users
-- category: DQL
-- description: One user by id, without the password hash; read on every request to load the logged-in user.
--
-- Parameters
--   :user_id   the id stored in the session
SELECT user_id,
       username,
       email,
       role,
       is_active,
       created_at
FROM app_user
WHERE user_id = :user_id;
