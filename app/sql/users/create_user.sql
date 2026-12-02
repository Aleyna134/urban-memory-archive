-- feature: users
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Registers a new user; the role is left to the column default (contributor).
--
-- Parameters
--   :username        chosen username
--   :email           email address
--   :password_hash   werkzeug.security hash of the password (never the password)
--
-- Result: one row
--   user_id, username, role
--
-- role and is_active are not listed, so their column defaults apply: every new
-- account is an active contributor. Promotion is a separate admin action
-- (users/change_role).
--
-- Rejected by the database, not checked here:
--   a username or email equal to an existing one ignoring case
--     unique indexes on lower(username) / lower(email)  -> UniqueViolation
--   a blank username or an email without "@"
--     CHECK constraints on app_user                      -> CheckViolation
INSERT INTO app_user (username, email, password_hash)
VALUES (:username, :email, :password_hash)
RETURNING user_id,
          username,
          role;
