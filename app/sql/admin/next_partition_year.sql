-- feature: admin
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: The year the "create next year" action creates: the year after the latest partition or archive.
--
-- Parameters: none
--
-- Result: exactly one row
--   next_year   one more than the latest year in moderation_log_partition,
--               counting attached partitions and archives alike, since a year
--               that was archived cannot be created again
--
-- An aggregate without GROUP BY always returns one row. If no partition or
-- archive existed at all, max() would be NULL and the next year is the current
-- calendar year in Europe/Istanbul, the zone every log boundary uses.
SELECT coalesce(max(mp.log_year) + 1,
                extract(year FROM now() AT TIME ZONE 'Europe/Istanbul')::int) AS next_year
FROM moderation_log_partition mp;
