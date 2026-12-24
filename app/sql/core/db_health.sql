-- feature: core
-- category: DQL
-- description: Liveness check: database name, number of places in a given status, server time.
--
-- Parameters
--   :status   'active' or 'merged'; the places counted are those with this status
SELECT current_database()                                   AS database,
       (SELECT count(*) FROM place WHERE status = :status)  AS place_count,
       now()                                                AS checked_at;
