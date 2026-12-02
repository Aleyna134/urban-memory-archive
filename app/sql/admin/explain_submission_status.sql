-- feature: admin
-- owner: Karaagac
-- category: DQL
-- author: agent
-- description: Query plan of the moderation queue, to show the effect of the index submission_status.
--
-- Parameters: none
--
-- Result: one row per line of the plan, in a single text column named
-- "QUERY PLAN" (with a space, as PostgreSQL names it).
--
-- The statement is the core of moderation/list_pending_submissions: pending
-- submissions, oldest first. The btree index idx_submission_status on
-- submission (status, submitted_at) serves both halves: the equality on its
-- first column finds the pending rows, and within one status the entries are
-- already in submitted_at order. COSTS OFF keeps only the plan's shape.
--
-- What the plan shows
--   With the index, on a large enough submission table: a Bitmap Index Scan on
--   idx_submission_status with Index Cond (status = 'pending') followed by a
--   Sort; with many more decided submissions, an Index Scan using
--   idx_submission_status that already returns the rows in submitted_at order,
--   so only an Incremental Sort on the tie-breaker submission_id remains.
--   Without the index: Seq Scan on submission with Filter
--   (status = 'pending'), then a Sort on submitted_at, submission_id.
--   On the seed data (24 submissions, 2 pages) the plan is a Seq Scan with or
--   without the index: reading two pages is cheaper than any index lookup. In a
--   test copy of the seeded database with 7 pending submissions and generated
--   decided ones, the planner switched to the index at about 400 submissions
--   and to the ordered Index Scan at about 3,000.
EXPLAIN (COSTS OFF)
SELECT s.submission_id,
       s.title,
       s.submitted_at
FROM submission s
WHERE s.status = 'pending'
ORDER BY s.submitted_at,
         s.submission_id;
