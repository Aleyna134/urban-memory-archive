-- feature: core
-- owner: Both
-- category: DQL
-- author: agent
-- description: Liveness check: database name, number of places in a given status, server time.
SELECT current_database()                                   AS database,
       (SELECT count(*) FROM place WHERE status = :status)  AS place_count,
       now()                                                AS checked_at;
