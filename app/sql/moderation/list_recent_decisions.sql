-- feature: moderation
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: The newest approve and reject decisions on submissions and places, read from the moderation log.
--
-- Parameters
--   :limit   maximum number of rows
--
-- Result: one row per decision, newest first
--   log_id, logged_at, action   action is submission_approved, submission_rejected,
--                               place_approved or place_rejected
--   target_kind                 'submission' or 'place'
--   target_id                   submission_id or place_id
--   target_title                the submission's title, or the place's current
--                               primary name; NULL for a place without a current
--                               name (a place merged since its decision has
--                               handed its names to the place it was merged into)
--   actor_username              the reviewer
--   note                        the review note (submissions only; NULL otherwise)
--
-- The log rows are written by the review triggers, never by the application,
-- so this list is exactly the decisions the database accepted.
--
-- moderation_log is partitioned by year. The query reads the parent table, so
-- every attached year is searched; a year that has been detached into an
-- archive table is no longer part of the live log and its decisions are not
-- listed.
--
-- target_id is not a foreign key (one column points at different tables
-- depending on target_kind), so the two lookups are LEFT JOINs that also test
-- target_kind: a submission title is only looked up for a submission entry and
-- a place name only for a place entry. coalesce then picks whichever matched.
--
-- Newest first: logged_at descending. Entries written in one transaction share
-- logged_at (now() is the transaction start), so log_id, which grows with each
-- insert, breaks the tie.
SELECT ml.log_id,
       ml.logged_at,
       ml.action,
       ml.target_kind,
       ml.target_id,
       coalesce(s.title, pc.name) AS target_title,
       actor.username             AS actor_username,
       ml.note
FROM moderation_log ml
LEFT JOIN submission s
       ON ml.target_kind = 'submission'
      AND s.submission_id = ml.target_id
LEFT JOIN place_current pc
       ON ml.target_kind = 'place'
      AND pc.place_id = ml.target_id
LEFT JOIN app_user actor ON actor.user_id = ml.actor_id
WHERE ml.action IN ('submission_approved', 'submission_rejected',
                    'place_approved', 'place_rejected')
ORDER BY ml.logged_at DESC,
         ml.log_id DESC
LIMIT :limit;
