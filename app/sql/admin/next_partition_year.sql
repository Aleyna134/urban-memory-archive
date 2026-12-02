-- feature: admin
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: The year the "create partition" form suggests: the first year from the current one on with no partition and no archive.
--
-- Parameters: none
--
-- Result: exactly one row
--   next_year   the earliest year from the current calendar year in
--               Europe/Istanbul up to 2100 that has neither an attached
--               partition nor an archive; NULL when every one of those years
--               is taken
--
-- Taken years come from the view moderation_log_partition, the same list
-- admin/list_partitions shows and create_moderation_log_partition checks: it
-- holds the attached partitions and the detached archives. An archived year
-- counts as taken because create_moderation_log_partition refuses to create it
-- again. 2100 is the last year that function accepts.
--
-- generate_series lists every candidate year in order, NOT EXISTS keeps the
-- free ones, and LIMIT 1 takes the first. So a gap is found before any later
-- year: in 2026, with 2026, 2027 and 2030 attached, the answer is 2028, not
-- 2031.
-- The current year is computed in Europe/Istanbul, the zone every partition
-- boundary uses. The search is a scalar subquery so that the statement still
-- returns its one row, with NULL, when no year is free.
SELECT (SELECT y.year
        FROM generate_series(extract(year FROM now() AT TIME ZONE 'Europe/Istanbul')::int,
                             2100) AS y (year)
        WHERE NOT EXISTS (SELECT 1
                          FROM moderation_log_partition mp
                          WHERE mp.log_year = y.year)
        ORDER BY y.year
        LIMIT 1) AS next_year;
