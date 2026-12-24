-- feature: admin
-- category: DQL
-- description: The year the "create partition" form suggests: the first year from the current one on with no partition and no archive.
--
-- Parameters: none
SELECT (SELECT y.year
        FROM generate_series(extract(year FROM now() AT TIME ZONE 'Europe/Istanbul')::int,
                             2100) AS y (year)
        WHERE NOT EXISTS (SELECT 1
                          FROM moderation_log_partition mp
                          WHERE mp.log_year = y.year)
        ORDER BY y.year
        LIMIT 1) AS next_year;
