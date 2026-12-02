-- feature: submissions
-- owner: Karaagac
-- category: DML
-- author: agent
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
--
-- Result: one row
--   submission_id
--
-- The linked places are added afterwards with submissions/link_place, in the
-- same transaction, so a submission and its links are stored together or not
-- at all.
--
-- status, reviewed_by, reviewed_at and review_note are not listed. status takes
-- its default 'pending'; the review trigger refuses a row inserted in any other
-- state, so a submission can only be approved later by a curator.
--
-- Form fields arrive as text. nullif(..., '') turns an empty field into NULL
-- before the cast to date, so "unknown" is stored as NULL and never as a
-- guessed date. Text that consists only of spaces is stored as NULL too, so
-- that it counts as "no text" for the content check below.
--
-- Rejected by the database, not checked here:
--   neither text nor file          submission_has_content_ck   -> CheckViolation
--   an unknown kind or blank title CHECK constraints            -> CheckViolation
--   earliest date after latest     submission_source_date_ck   -> CheckViolation
--   a date that is not a date      cast to date                -> InvalidDatetimeFormat
--                                                                 or DatetimeFieldOverflow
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
