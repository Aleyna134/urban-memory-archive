-- feature: users
-- category: DML
-- description: Registers a new user; the role is left to the column default (contributor).
--
-- Parameters
--   :username        chosen username
--   :email           email address
--   :password_hash   werkzeug.security hash of the password (never the password)
INSERT INTO app_user (username, email, password_hash)
VALUES (:username, :email, :password_hash)
RETURNING user_id,
          username,
          role;
