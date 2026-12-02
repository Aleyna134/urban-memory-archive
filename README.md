# Urban Memory Archive

CENG454 Database Applications project — Aleyna Karaağaç, Irmak Su Yıldız
(Gazi University, Computer Engineering).

A database-backed archive of places in Ankara that have disappeared, closed or
changed over time, together with the memories, photographs and documents
attached to them. Built on PostgreSQL 16 with hand-written SQL (psycopg 3, no
ORM), Flask and Leaflet.

## Documentation

- `docs/PROPOSAL.md` — the approved project proposal
- `docs/SCHEMA_DECISIONS.md` — the database design and the reasoning behind it
- `docs/QUERY_CATALOG.md` — index of every SQL statement the application runs

## Setup

Requires PostgreSQL 16 (with the `pg_trgm` and `btree_gist` contrib modules) and
Python 3.12.

```
psql -U postgres -f db/setup_local.sql      # creates the role and the database
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
python scripts/dbtool.py reset              # builds the schema
python scripts/dbtool.py test               # runs the schema tests
```

## Structure

```
app/            Flask application; all SQL lives in app/sql/<feature>/
db/migrations/  schema: tables, constraints, triggers, functions
db/tests/       SQL-level tests of the schema
scripts/        database and query tooling
docs/           proposal, design decisions, query catalog
```
