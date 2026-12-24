-- feature: collections
-- category: DDL
-- description: Drops the materialized view of a published report; it can be published again later.
--
-- Parameters
--   :view_code   a view_code from report_view
--   :actor_id    the admin doing it
SELECT drop_report_view(:view_code, :actor_id);
