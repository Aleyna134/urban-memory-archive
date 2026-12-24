-- feature: collections
-- category: DDL
-- description: Creates the materialized view of a predefined report and fills it with the current data.
--
-- Parameters
--   :view_code   a view_code from report_view (never a view name or definition)
--   :actor_id    the admin doing it
SELECT publish_report_view(:view_code, :actor_id);
