-- feature: admin
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: The live moderation log, newest first, optionally of one year, with the actor's username.
--
-- Parameters
--   :year    calendar year in Europe/Istanbul; NULL = every attached year
--   :limit   maximum number of rows; NULL = all
--
-- Result: one row per log entry in an attached partition
--   log_id, logged_at, actor_username (NULL when there is no actor), action,
--   target_kind, target_id, note   (as in admin/read_archive)
-- Order: logged_at descending, then log_id descending (newest first).
--
-- Archived years are no longer part of moderation_log, so their entries do not
-- appear here; a year that is archived returns no rows.
--
-- Year filter and partition pruning
--   The year is turned into a range on the partition key itself: from
--   midnight of 1 January of :year to midnight of 1 January of :year + 1, both
--   in Europe/Istanbul, exactly the boundaries the partitions are created with.
--   A condition on logged_at lets PostgreSQL skip every partition whose range
--   cannot contain matching rows (partition pruning); a condition on a value
--   computed from logged_at, such as its year, would not.
--   Without a year, make_timestamptz(NULL, ...) is NULL and coalesce widens the
--   range to -infinity .. infinity, so every partition is read. This keeps one
--   plain range test instead of ":year IS NULL OR ...", which the pruning logic
--   could not use.
--   make_timestamptz is a stable function, so the partitions are pruned when
--   execution starts. EXPLAIN on the seeded database for :year = 2025 showed
--   "Append" with "Subplans Removed: 2" and a single scan of
--   moderation_log_2025, both for a plan made for the given value and for a
--   generic prepared plan ($1); with :year NULL all three partitions are
--   scanned.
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
