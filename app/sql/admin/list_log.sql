-- feature: admin
-- category: DQL
-- description: The live moderation log, newest first, optionally of one year, with the actor's username.
--
-- Parameters
--   :year    calendar year in Europe/Istanbul; NULL = every attached year
--   :limit   maximum number of rows; NULL = all
SELECT ml.log_id,
       ml.logged_at,
       u.username AS actor_username,
       ml.action,
       ml.target_kind,
       ml.target_id,
       ml.note
FROM moderation_log ml
LEFT JOIN app_user u ON u.user_id = ml.actor_id
WHERE ml.logged_at >= coalesce(make_timestamptz(:year::int, 1, 1, 0, 0, 0, 'Europe/Istanbul'),
                               '-infinity')
  AND ml.logged_at <  coalesce(make_timestamptz(:year::int + 1, 1, 1, 0, 0, 0, 'Europe/Istanbul'),
                               'infinity')
ORDER BY ml.logged_at DESC,
         ml.log_id DESC
LIMIT :limit::int;
