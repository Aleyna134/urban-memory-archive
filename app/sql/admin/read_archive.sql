-- feature: admin
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: The entries of an archived (detached) moderation log year, oldest first, with the actor's username.
--
-- Parameters
--   :year    an archived log year (state 'archived' in admin/list_partitions)
--   :limit   maximum number of rows; NULL = all
--
-- Result: one row per log entry of that year
--   log_id, logged_at
--   actor_username   NULL when the entry has no actor
--   action           e.g. 'submission_approved', 'places_merged'
--   target_kind      'submission', 'place', 'user', 'collection',
--                    'place_type' or 'system'
--   target_id        id of the target row; NULL for system entries
--   note
-- Order: logged_at, then log_id (oldest first).
--
-- The archive table's name is never written here: read_moderation_log_archive
-- looks it up in moderation_log_archive by year and reads it with
-- format('%I'). It returns rows of the moderation_log row type, so the result
-- can be joined and ordered like a table. LEFT JOIN, because actor_id may be
-- NULL.
--
-- Rejected by the database:
--   no archive exists for :year   -> UndefinedTable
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
