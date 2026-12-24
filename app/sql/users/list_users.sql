-- feature: users
-- category: DQL
-- description: Users for the admin list, filtered by role, active flag and a username/email search.
--
-- Parameters (each one NULL = no filter)
--   :role        'contributor', 'curator' or 'admin'
--   :is_active   true = only active accounts, false = only deactivated ones
--   :search      text that must occur in the username or the email, any case
SELECT user_id,
       username,
       email,
       role,
       is_active,
       created_at
FROM app_user
WHERE (:role::text IS NULL OR role = :role)
  AND (:is_active::boolean IS NULL OR is_active = :is_active)
  AND (:search::text IS NULL
       OR position(lower(:search) IN lower(username)) > 0
       OR position(lower(:search) IN lower(email)) > 0)
ORDER BY lower(username);
