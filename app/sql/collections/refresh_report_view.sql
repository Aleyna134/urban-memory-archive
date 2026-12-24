-- feature: collections
-- category: DDL
-- description: Recomputes the rows of a published report view from the current data.
--
-- Parameters
--   :view_code   a view_code from report_view
--   :actor_id    the admin doing it
SELECT refresh_report_view(:view_code, :actor_id);
