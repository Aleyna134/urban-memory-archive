-- feature: submissions
-- category: DML
-- description: Creates a pending memory or source submitted by a user and returns its id.
--
-- Parameters
--   :submitted_by           user_id of the contributor
--   :kind                   'memory', 'oral_account', 'photo', 'document' or 'newspaper_clipping'
--   :title                  title shown in lists
--   :body                   the text of the memory or source; NULL or blank = no text
--   :file_path              path of the uploaded file under instance/uploads; NULL = no file
--   :source_date_earliest   earliest date the memory or source dates from, as text
--                           'YYYY-MM-DD'; NULL or '' = unknown
--   :source_date_latest     latest such date, same format; NULL or '' = unknown
INSERT INTO submission (submitted_by, kind, title, body, file_path,
                        source_date_earliest, source_date_latest)
VALUES (:submitted_by,
        :kind,
        :title,
        nullif(btrim(:body::text), ''),
        :file_path,
        nullif(:source_date_earliest::text, '')::date,
        nullif(:source_date_latest::text, '')::date)
RETURNING submission_id;
