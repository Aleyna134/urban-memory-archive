-- feature: collections
-- category: DQL
-- description: The predefined report views, whether each is published as a materialized view, and when it was last refreshed.
--
-- Parameters: none
SELECT view_code,
       view_name,
       title,
       is_published,
       last_refreshed_at
FROM report_view_status
ORDER BY title,
         view_code;
