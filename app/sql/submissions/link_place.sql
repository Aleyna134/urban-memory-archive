-- feature: submissions
-- category: DML
-- description: Links a submission to one place it is about.
--
-- Parameters
--   :submission_id   the submission, normally just created by submissions/insert_submission
--   :place_id        a place the submission is about
INSERT INTO submission_place (submission_id, place_id)
VALUES (:submission_id, :place_id);
