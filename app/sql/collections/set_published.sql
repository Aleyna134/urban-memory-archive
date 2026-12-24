-- feature: collections
-- category: DML
-- description: Publishes or unpublishes a collection and logs it in one statement; only an active curator or admin may.
--
-- Parameters
--   :collection_id   the collection
--   :is_published    true = publish, false = unpublish
--   :actor_id        the curator or admin doing it
WITH changed AS (
    UPDATE collection AS c
    SET is_published = :is_published::boolean,
        published_at = CASE WHEN :is_published::boolean THEN now() END
    WHERE c.collection_id = :collection_id
      AND c.is_published <> :is_published::boolean
      AND EXISTS (SELECT 1
                  FROM app_user AS actor
                  WHERE actor.user_id = :actor_id
                    AND actor.is_active
                    AND actor.role IN ('curator', 'admin'))
    RETURNING c.collection_id,
              c.title,
              c.is_published,
              c.published_at
),
logged AS (
    INSERT INTO moderation_log (actor_id, action, target_kind, target_id)
    SELECT :actor_id,
           CASE WHEN changed.is_published THEN 'collection_published'
                ELSE 'collection_unpublished'
           END,
           'collection',
           changed.collection_id
    FROM changed
)
SELECT collection_id,
       title,
       is_published,
       published_at
FROM changed;
