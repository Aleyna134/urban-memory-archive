-- feature: core
-- category: DQL
-- description: Headline counts for the landing page: public places, approved submissions, published collections.
SELECT (SELECT count(*) FROM place
        WHERE status = 'active' AND review_status = 'approved')   AS place_count,
       (SELECT count(*) FROM submission WHERE status = 'approved') AS submission_count,
       (SELECT count(*) FROM collection WHERE is_published)        AS collection_count;
