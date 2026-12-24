# Urban Memory Archive

CENG454 Database Applications project — Aleyna Karaağaç, Irmak Su Yıldız
(Gazi University, Computer Engineering).

A database-backed archive of places in Ankara that have disappeared, closed or
changed over time — bookstores, cinemas, cafés, arcades — together with the
memories, photographs and documents attached to them. Contributors submit
places and sources; curators review them, find duplicate records and merge
them; administrators maintain the database from inside the application.

The database is the centre of the project:

- **History instead of single values.** A place's names, addresses and types
  are rows with validity periods (`daterange`), not columns that get
  overwritten.
- **Uncertain dates are stored as uncertain.** "Opened sometime in the 1980s"
  is kept as earliest and latest bounds, separate from exactly known periods.
  Exclusion constraints apply only to what is certain, and every query that
  asks "what existed in year Y" answers with *confirmed* or *possibly active*.
- **Integrity lives in the database.** CHECK and EXCLUDE constraints, triggers
  and stored functions enforce the review workflow, the merge, the roles and
  the run-time DDL. The Python code catches the database's refusal and shows
  it.
- **Every SQL statement is hand-written** and stored in its own file under
  `app/sql/`. There is no ORM and no query builder; Python contains no SQL.

## Technologies

PostgreSQL 16 with `pg_trgm` and `btree_gist` · Python 3.12 · psycopg 3 ·
Flask · Jinja2 with plain HTML, CSS and JavaScript · Leaflet with
OpenStreetMap tiles. Distances are computed by the hand-written SQL function
`haversine_km`; PostGIS is not used.

## Setup

Requires PostgreSQL 16 (with the `pg_trgm` and `btree_gist` contrib modules,
which ship with the standard installers) and Python 3.12.

```
psql -U postgres -f db/setup_local.sql      # creates the role and the database (once)
python -m venv .venv
source .venv/bin/activate                   # Windows: .venv\Scripts\activate
pip install -r requirements.txt
cp .env.example .env                        # Windows: copy .env.example .env
python scripts/dbtool.py reset              # drops, builds the schema, loads the demo data
```

`.env` holds `DATABASE_URL` (default
`postgresql://uma:uma@localhost:5432/uma`) and `FLASK_SECRET_KEY`, the key
that signs login sessions. Set it to a random value, for example the output of
`python -c "import secrets; print(secrets.token_hex(32))"`; when it is left
empty the application generates one each time it starts, which logs everyone
out on restart.

## Running

```
flask --app app run --debug
```

Then open <http://127.0.0.1:5000>. The map needs an internet connection for
the OpenStreetMap tiles and the Leaflet library.

### Demo accounts

All demo accounts use the password `demo1234`.

| Username | Role | Notes |
| --- | --- | --- |
| `admin`, `deniz` | admin | everything, including users, place types, report views, partitions and indexes |
| `curator`, `elif` | curator | moderation queue, duplicates and merges, collections |
| `contributor`, `burak`, `zeynep` | contributor | add places, submit memories and sources |
| `kemal` | contributor | deactivated account; cannot log in |

Visitors who are not logged in can search, open the map, read place pages,
published collections and the reports.

The demo data describes invented places (marked `[demo]` in their
descriptions) set in real Ankara neighbourhoods; it is there to exercise every
feature, not to document the city.

`python scripts/dbtool.py reset` restores the demo data at any time.

## Tests and checks

```
python scripts/dbtool.py test       # SQL-level tests of the schema (db/tests/)
pytest                              # query and page tests against the real database
python scripts/queries.py check     # every statement is in app/sql/ with a complete header
python scripts/queries.py catalog   # regenerates docs/QUERY_CATALOG.md
python scripts/queries.py bundle    # regenerates all_queries.sql
```

All tests run inside transactions that are rolled back, so they leave the demo
data untouched.

## Documentation

| File | Contents |
| --- | --- |
| `docs/SCHEMA_DECISIONS.md` | the database design and the reasoning behind it |
| `docs/ER_DIAGRAM.md` | entity–relationship diagram |
| `docs/QUERY_CATALOG.md` | index of every SQL statement the application runs |
| `all_queries.sql` | the application queries, then the database setup, schema and seed data, in one file, for reading |

## Structure

```
app/
  __init__.py          application factory
  db.py  queries.py    database access and the query registry
  auth.py              login, sessions, role checks
  periods.py           reading and describing exact / uncertain periods
  errors.py            turns database errors into readable messages
  display.py           template filters that tidy stored text for display
  blueprints/          one module per feature (routes)
  sql/<feature>/       every SQL statement the application runs, one per file
  templates/  static/  pages, styles, scripts
db/
  setup_local.sql      one-time creation of the role and database
  migrations/          the schema: tables, constraints, triggers, functions
  seed/                reference data and demo data
  tests/               SQL-level tests of the schema
tests/                 pytest: queries and pages against PostgreSQL
scripts/               dbtool.py (reset | test), queries.py (check | catalog | bundle)
docs/                  design decisions, ER diagram, query catalog
all_queries.sql        generated listing of the project's SQL
```

### Finding a query

Each file in `app/sql/<feature>/` holds one statement and starts with a header
naming its feature, SQL category, purpose and parameters. Python refers to it by
path — `db.fetch_all("search/search_places", year=1985)` runs
`app/sql/search/search_places.sql` — so the route that uses a query and the
file that holds it can always be found from one another.
`docs/QUERY_CATALOG.md` lists them all.

| Folder | Feature |
| --- | --- |
| `places` | add and edit a place and its name, address and type history |
| `search` | search by current or former name, type, neighbourhood and year |
| `map` | places confirmed or possibly active in a year |
| `timeline` | the place page: every change of one place in order |
| `duplicates` | duplicate candidates by name similarity and distance |
| `merge` | merging two records, and the merge history |
| `place_types` | place types and their detail fields |
| `users` | registration, login, roles |
| `submissions` | memories and sources linked to places |
| `moderation` | the review queue and decisions |
| `reports` | type trends, most remembered places, places without a verified source |
| `collections` | collections and published report views |
| `admin` | log partitions, managed indexes, query plans |
| `core` | lookups shared by several features |
