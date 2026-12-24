-- feature: moderation
-- category: DQL
-- description: The newest approve and reject decisions on submissions and places, read from the moderation log.
--
-- Parameters
--   :limit   maximum number of rows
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
