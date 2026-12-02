-- One-time local setup. Run as the postgres superuser:
--   psql -U postgres -f db/setup_local.sql
-- Creates the application role and database used by DATABASE_URL in .env.
-- pg_trgm and btree_gist are trusted extensions, so the database owner can
-- create them; the migrations do that.
CREATE ROLE uma LOGIN PASSWORD 'uma';
CREATE DATABASE uma OWNER uma ENCODING 'UTF8';
