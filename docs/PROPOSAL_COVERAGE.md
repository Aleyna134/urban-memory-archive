# Proposal coverage

One section per functionality of `docs/PROPOSAL.md`, in the proposal's order:
where it is in the application, which SQL statements implement it, and which
schema objects it relies on. Query names are paths under `app/sql/`
(`search/search_places` is `app/sql/search/search_places.sql`); schema objects
are defined in `db/migrations/`.

| # | Functionality | SQL category | Owner | Pages | Query folder |
| --- | --- | --- | --- | --- | --- |
| 1 | Database schema setup | DDL | Both | — | `db/migrations/` |
| 2 | Add and edit a place with its history | DML | Yıldız | `/places/new`, `/places/<id>/edit`, `/places/mine` | `places` |
| 3 | Search places | DQL | Yıldız | `/search` | `search` |
| 4 | Map view with year selector | DQL | Yıldız | `/map` | `map` |
| 5 | Place timeline page | DQL | Yıldız | `/places/<id>` | `timeline` |
| 6 | Duplicate candidate detection | DQL | Yıldız | `/duplicates`, `/duplicates/<a>/<b>` | `duplicates` |
| 7 | Merge duplicate records | DML | Both | `/duplicates/<a>/<b>`, `/merges`, `/merges/<id>` | `merge` |
| 8 | Place types and subtype fields | DML, DDL | Yıldız | `/place-types`, `/place-types/<id>` | `place_types` |
| 9 | Registration and role management | DML, DQL | Karaağaç | `/register`, `/login`, `/admin/users` | `users` |
| 10 | Submit a memory or source | DML | Karaağaç | `/submissions/new`, `/submissions/mine`, `/submissions/<id>` | `submissions` |
| 11 | Moderation queue | DQL, DML | Karaağaç | `/moderation` | `moderation` |
| 12 | Reports | DQL | Karaağaç | `/reports` | `reports` |
| 13 | Collections and report views | DML, DDL, DQL | Karaağaç | `/collections`, `/collections/manage`, `/admin/report-views` | `collections` |
| 14 | Admin maintenance | DDL | Karaağaç | `/admin/partitions`, `/admin/indexes` | `admin` |

## 1. Database schema setup (DDL · Both)

The schema is four migration files applied in order by
`python scripts/dbtool.py reset`, followed by the seed files.

| File | Contents |
| --- | --- |
| `001_core.sql` | extensions `pg_trgm`, `btree_gist`; `app_user`, `neighbourhood`, `place_type`; the temporal tables `place`, `place_name`, `place_address`, `place_type_assignment`; `fuzzy_ok` / `fuzzy_possible` / `fuzzy_certain`; `search_key`; `haversine_km`; view `place_current` |
| `002_contributions.sql` | partitioned `moderation_log` with yearly partitions; `submission`, `submission_place`; review triggers; `collection`, `collection_place`; `duplicate_dismissal` |
| `003_merge.sql` | `place_merge`; `merge_places()`; the trigger that freezes merged places |
| `004_admin_ddl.sql` | whitelist tables `detail_field_catalog`, `managed_index`, `report_view`; the functions that run DDL from them; partition create / detach / archive functions |

What the proposal names, and where it is:

| Proposal item | In the schema |
| --- | --- |
| Range types | `valid_period daterange` on the four temporal tables; generated `possible_period` and `certain_period` |
| Uncertain dates as bounds | `start_earliest`, `start_latest`, `end_earliest`, `end_latest`, `is_ongoing`, validated by `fuzzy_ok` in a CHECK |
| CHECK constraints | period shape, roles, statuses, coordinates inside valid ranges, review state (`*_review_state_ck`), non-blank names and titles, `submission_has_content_ck`, `place_type_detail_table_ck` |
| EXCLUDE constraints | on `place_name` (primary names), `place_address`, `place_type_assignment`: `(place_id WITH =, certain_period WITH &&)` using `btree_gist` — two facts of one place cannot both be certain at the same time |
| Triggers | review workflow (`*_review_before`, `*_review_once`, `*_review_after`), frozen merged places (`*_reject_merged`, `place_merge_state`), no new links to rejected places, `place_touch` |
| Stored functions | `merge_places`, `assert_role`, `haversine_km`, `search_key`, `add_detail_field`, `set_place_detail`, `get_place_details`, partition, index and report-view functions |
| Views and materialized views | `place_current`, `moderation_log_partition`, `managed_index_status`, `report_view_status`; materialized `mv_closed_cinemas`, `mv_type_trend` created on request |
| Partitioned log table | `moderation_log PARTITION BY RANGE (logged_at)`, one partition per year |

Tests: `db/tests/schema_test.sql` (run with `python scripts/dbtool.py test`).
Design reasoning: `docs/SCHEMA_DECISIONS.md`.

## 2. Add and edit a place with its history (DML · Yıldız)

- **Pages:** `/places/new` (place, first name, address, type and lifetime in
  one transaction), `/places/<id>/edit` (description and lifetime; add, change
  and remove name, address and type rows; type-specific details),
  `/places/mine`.
- **Queries (`places/`):** `insert_place`, `update_place`, `insert_name`,
  `update_name`, `delete_name`, `insert_address`, `update_address`,
  `delete_address`, `insert_type`, `update_type`, `delete_type` (DML);
  `get_place`, `get_name`, `get_address`, `get_type`, `list_names`,
  `list_addresses`, `list_types`, `list_my_places` (DQL).
- **Schema:** the four temporal tables; `fuzzy_ok` CHECKs; the EXCLUDE
  constraints, which refuse a second certain name, address or type for the same
  time; `place_touch`; `*_reject_merged`.
- **Periods:** every form offers *exact* (start and optional end, stored as
  `valid_period`), *uncertain* (earliest/latest for start and end, or still
  open) and *unknown* (all NULL). A date is never guessed.

## 3. Search places (DQL · Yıldız)

- **Page:** `/search` — name, type, neighbourhood and year, in any
  combination.
- **Query:** `search/search_places`.
- **Schema:** `pg_trgm` word similarity over `search_key(name)` on every name
  row, so former names and aliases match, misspellings match, and Turkish
  letters match their plain spellings; `possible_period` / `certain_period`
  against the year; `place_current` for the values shown; managed index
  `place_name_trgm`.
- A result found through a former name or alias shows which name matched. With
  a year, each result is marked confirmed or possible.

## 4. Map view with year selector (DQL · Yıldız)

- **Pages:** `/map`; JSON at `/api/map?year=&type=`.
- **Queries:** `map/map_places`, `map/year_range`.
- **Schema:** `certain_period && year` gives *confirmed*, `possible_period &&
  year` without it gives *possibly active*; the name, address and type shown
  are the ones valid in that year; managed index `place_possible_period`.
- Leaflet with OpenStreetMap tiles draws what the query returns; the same rows
  are listed under the map.

## 5. Place timeline page (DQL · Yıldız)

- **Page:** `/places/<id>`.
- **Queries (`timeline/`):** `place_timeline` (lifetime, names, addresses and
  types as one ordered list, a UNION ALL over the history tables),
  `get_place_header`, `resolve_place`, `list_merged_sources`,
  `list_place_types_held`; also `submissions/list_for_place` and
  `place_types/get_place_details`.
- **Schema:** the temporal tables; `place.merged_into_id` (an old address of a
  merged place redirects to the surviving record); `place_merge`.

## 6. Duplicate candidate detection (DQL · Yıldız)

- **Pages:** `/duplicates` (similarity and distance thresholds are form
  fields), `/duplicates/<a>/<b>` (side-by-side comparison).
- **Queries (`duplicates/`):** `list_candidates` (self-join of names on trigram
  similarity of `search_key(name)`, combined with `haversine_km` between
  addresses), `get_pair`, `dismiss_pair`.
- **Schema:** `pg_trgm`, `haversine_km`, `search_key`, `duplicate_dismissal`
  (a pair a curator marked "not duplicates" is not proposed again), managed
  index `place_name_trgm`.

## 7. Merge duplicate records (DML · Both)

- **Pages:** the merge forms on `/duplicates/<a>/<b>`; `/merges`;
  `/merges/<id>` (what happened to every row of the merged record).
- **Queries (`merge/`):** `merge_places` (one call to the database function,
  run inside one transaction), `list_merges`, `get_merge`,
  `list_merge_outcome`.
- **Schema:** `merge_places()` — checks the role, locks both places, writes the
  full previous state of the source to `place_merge.source_snapshot`, moves
  names, addresses, types, submission links, collection entries, dismissals and
  detail values to the target, resolves conflicts (identical rows dropped,
  conflicting names kept as aliases, conflicting address/type rows trimmed with
  multirange arithmetic), marks the source merged and writes the log entry.
  Everything succeeds or nothing does. `place_merge_state` and the
  `*_reject_merged` triggers keep a merged place frozen afterwards.

## 8. Place types and subtype fields (DML, DDL · Yıldız)

- **Pages:** `/place-types`, `/place-types/<id>`; type-specific values are
  entered on `/places/<id>/edit`.
- **Queries (`place_types/`):** `insert_type`, `rename_type`,
  `set_type_active` (DML); `add_detail_field` (DDL, through the database
  function); `set_place_detail` (DML through the function); `list_types`,
  `get_type`, `list_type_fields`, `list_available_fields`,
  `get_place_details` (DQL).
- **Schema:** `detail_field_catalog` is the predefined list. `add_detail_field
  (type id, field id, actor)` reads the column name and data type from the
  catalog and runs `CREATE TABLE place_detail_<type code>` / `ALTER TABLE …
  ADD COLUMN` with `format('%I')`. The application passes two ids; no column
  name ever comes from user input.

## 9. Registration and role management (DML, DQL · Karaağaç)

- **Pages:** `/register`, `/login`, `/admin/users`.
- **Queries (`users/`):** `create_user`, `change_role`, `set_active` (DML);
  `get_user_by_login`, `get_user_by_id`, `list_users`, `count_active_admins`
  (DQL).
- **Schema:** `app_user` with a role CHECK and case-insensitive unique username
  and e-mail; `assert_role()`, called by every privileged database function;
  role changes are written to `moderation_log` in the same statement; the last
  active admin cannot be demoted or deactivated.
- Passwords are stored as `werkzeug.security` hashes.

## 10. Submit a memory or source (DML · Karaağaç)

- **Pages:** `/submissions/new`, `/submissions/mine`, `/submissions/<id>`.
- **Queries (`submissions/`):** `insert_submission`, `link_place` (DML, in one
  transaction); `list_my_submissions`, `get_submission`, `list_places_by_ids`,
  `list_for_place` (DQL).
- **Schema:** `submission` (kind: memory, oral account, photo, document,
  newspaper clipping; a source date window; `submission_has_content_ck`),
  `submission_place` (many-to-many), triggers that refuse links to merged or
  rejected places.

## 11. Moderation queue (DQL, DML · Karaağaç)

- **Page:** `/moderation`.
- **Queries (`moderation/`):** `list_pending_submissions`,
  `list_pending_places`, `list_recent_decisions`, `queue_counts` (DQL);
  `review_submission`, `review_place` (DML).
- **Schema:** a decision is a single UPDATE. The triggers check that the
  reviewer is an active curator or admin, stamp the time, refuse a second
  decision and write the entry to `moderation_log`.

## 12. Reports (DQL · Karaağaç)

- **Page:** `/reports`.
- **Queries (`reports/`):** `type_trend` (per neighbourhood: for each of the
  last 20 years and each type, confirmed and possible counts from the history
  rows, with first/last totals and the trend from window functions),
  `most_remembered`, `places_without_verified_source`.
- **Schema:** the temporal tables joined to a generated series of years;
  `submission` / `submission_place`; `place_current`.

## 13. Collections and report views (DML, DDL, DQL · Karaağaç)

- **Pages:** `/collections`, `/collections/<id>`, `/collections/manage`,
  `/collections/<id>/edit`, `/collections/reports/<view>`,
  `/admin/report-views`.
- **Queries (`collections/`):** `insert_collection`, `update_collection`,
  `add_place`, `remove_place`, `update_place_note`, `set_published` (DML);
  `publish_report_view`, `refresh_report_view`, `drop_report_view` (DDL,
  through database functions); `list_published`, `list_all`, `get_collection`,
  `list_collection_places`, `list_report_views`, `read_report_view` (DQL).
- **Schema:** `collection`, `collection_place`; `report_view` holds the
  predefined definitions ("Ankara's closed cinemas", the type trend);
  `publish_report_view` runs `CREATE MATERIALIZED VIEW` from that table,
  `refresh_report_view` runs `REFRESH`, `drop_report_view` drops it; all three
  require an admin.

## 14. Admin maintenance (DDL · Karaağaç)

- **Pages:** `/admin/partitions`, `/admin/partitions/<year>/archive`,
  `/admin/indexes`.
- **Queries (`admin/`):** `create_partition`, `detach_partition`,
  `create_index`, `drop_index` (DDL, through database functions);
  `list_partitions`, `next_partition_year`, `read_archive`, `list_log`,
  `list_indexes`, the four `explain_*` statements and
  `discourage_sequential_scans` (DQL).
- **Schema:** `create_moderation_log_partition(year)` creates the next
  partition; `detach_moderation_log_partition(year)` detaches a past year,
  renames it to an archive table and records it in `moderation_log_archive`;
  `read_moderation_log_archive(year)` keeps it readable. `managed_index` lists
  the indexes on frequently searched columns (`place_name_trgm`,
  `place_address_neighbourhood`, `place_possible_period`, `submission_status`);
  `create_managed_index` / `drop_managed_index` create and drop them. The index
  page shows the query plan of a matching search before and after.
