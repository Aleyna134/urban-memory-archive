-- feature: collections
-- category: DQL
-- description: The rows of a published report view, each as one JSON object whose keys are the view's columns in order.
--
-- Parameters
--   :view_code   a view_code from report_view
SELECT r.view_row AS row
FROM read_report_view(:view_code) WITH ORDINALITY AS r (view_row, row_number)
ORDER BY r.row_number;
