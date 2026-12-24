-- feature: admin
-- category: DQL
-- description: The entries of an archived (detached) moderation log year, oldest first, with the actor's username.
--
-- Parameters
--   :year    an archived log year (state 'archived' in admin/list_partitions)
--   :limit   maximum number of rows; NULL = all
SELECT a.log_id,
       a.logged_at,
       u.username AS actor_username,
       a.action,
       a.target_kind,
       a.target_id,
       a.note
FROM read_moderation_log_archive(:year::int) a
LEFT JOIN app_user u ON u.user_id = a.actor_id
ORDER BY a.logged_at,
         a.log_id
LIMIT :limit::int;
