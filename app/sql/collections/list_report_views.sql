-- feature: collections
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: The predefined report views, whether each is published as a materialized view, and when it was last refreshed.
--
-- Parameters: none
--
-- Result: one row per view in the report_view catalog
--   view_code           the code the admin page passes to the publish, refresh,
--                       drop and read queries
--   view_name           name of the materialized view in the database
--   title               human-readable title
--   is_published        true when the materialized view exists right now
--   last_refreshed_at   when its rows were last computed (publish or refresh);
--                       NULL while it is not published
-- Order: title, then view_code.
--
-- report_view_status reads is_published from the system catalog pg_matviews,
-- so it always says whether the view really exists; no stored flag can drift
-- from the truth.
SELECT view_code,
       view_name,
       title,
       is_published,
       last_refreshed_at
FROM report_view_status
ORDER BY title,
         view_code;
