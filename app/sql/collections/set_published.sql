-- feature: collections
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Publishes or unpublishes a collection and logs it in one statement; only an active curator or admin may.
--
-- Parameters
--   :collection_id   the collection
--   :is_published    true = publish, false = unpublish
--   :actor_id        the curator or admin doing it
--
-- Result: one row when the state changed, no row when nothing changed
--   collection_id, title, is_published, published_at
--
-- No row is returned (and nothing is written) when
--   the actor is not an active curator or admin,
--   the collection does not exist,
--   the collection is already in the requested state (publishing a published
--   collection does not move its published_at and does not log again),
--   :is_published is NULL.
--
-- How it is written
--
-- changed: the UPDATE. published_at is set together with is_published, now()
-- when publishing and NULL when unpublishing, because the CHECK
-- collection_publish_state_ck requires is_published = (published_at IS NOT NULL).
-- Its WHERE carries every rule, so a refused or pointless change simply
-- updates no row:
--   is_published <> :is_published   the state really changes
--   EXISTS (... app_user ...)       the actor is an active curator or admin;
--                                   the same test the database function
--                                   assert_role makes for reviews and merges
--
-- logged: a data-modifying CTE that writes collection_published or
-- collection_unpublished to moderation_log for exactly the row "changed"
-- returned. Both are parts of one statement, so the state change and its log
-- entry happen together or not at all.
--
-- Two curators publishing the same collection at the same moment: the second
-- UPDATE waits for the first one's row lock. When the first commits,
-- PostgreSQL re-checks the WHERE against the new row version; is_published is
-- already true, so the second statement updates nothing and logs nothing.
-- This is why the state test belongs in the UPDATE itself rather than in an
-- earlier SELECT.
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
