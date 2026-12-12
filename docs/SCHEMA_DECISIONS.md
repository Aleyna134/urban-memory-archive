# Schema decisions

Why the schema in `db/migrations/001–004` looks the way it does. Each section
states the decision, the reason, and what was deliberately left out.

## 1. Two temporal modes in one row

Every fact that holds over time (a place's lifetime, a name, an address, a type)
carries the same six columns and is in exactly one of two modes:

| Mode | Stored as | Meaning |
| --- | --- | --- |
| Exact | `valid_period daterange`, bounds NULL | Known start; known end or open-ended |
| Uncertain | `start_earliest`, `start_latest`, `end_earliest`, `end_latest`, `valid_period` NULL | Each end lies somewhere in a window; NULL bound = unknown |

`is_ongoing` says the fact is known not to have ended. For an exact row it must
equal "the period has no upper bound"; for an uncertain row it requires both end
bounds to be NULL.

"Opened sometime in the 1980s, closed between 2001 and 2004" is stored as
`start_earliest 1980-01-01, start_latest 1989-12-31, end_earliest 2001-01-01,
end_latest 2004-12-31`.

Why one table with two modes rather than separate tables for exact and
uncertain facts: a timeline or a map query needs both kinds in one ordered
result, and two tables would make every such query a UNION. The modes are kept
apart by a CHECK (`fuzzy_ok`), which is what the proposal means by "kept
separate from exactly known periods".

`fuzzy_ok` also rejects an uncertain row whose windows are single days at both
ends: such a row is exact, and every fact should have one representation. It
rejects `infinity` as a date as well; an open end is expressed by an unbounded
period, not by a date that is not a date.

## 2. Integrity only where the data is certain

`EXCLUDE USING gist (place_id WITH =, certain_period WITH &&)` on names
(primary names only), addresses and types: a place cannot have two names
(addresses, types) that are both certain on the same day. `btree_gist` is what
lets `place_id WITH =` sit in a GiST index beside the range.

The constraint is on `certain_period` (§3), which is exactly "where the data is
certain":

- For an exact row it is the whole period, so two exact rows may not overlap.
- For an uncertain row it is the core between its two windows. "Opened in the
  1980s, closed between 2001 and 2004" is certain from the end of 1989 to the
  start of 2001, and conflicts with another name that is certain in those years.
- Rows that only possibly overlap never conflict. Two "sometime in the 1980s"
  names both have an empty certain period and are both accepted; rejecting them
  would force contributors to invent precision.

The constraints are `DEFERRABLE INITIALLY IMMEDIATE`, which makes PostgreSQL
check them at the end of each statement instead of row by row. One `UPDATE` can
then move the boundary between two adjacent rows regardless of the order in
which it visits them.

Not enforced, deliberately: that history rows fall inside the place's lifetime.
Lifetimes are often the least certain fact we have, and a hard constraint would
block entering a well-documented name because the opening year is vague.

## 3. Derived periods are stored, queries use only those

Two generated columns on every temporal table:

- `possible_period` — the widest span in which the fact may have held:
  the exact period, or `[start_earliest, end_latest)`.
- `certain_period` — the span in which it definitely held: the exact period, or
  `[start_latest, end_earliest)` when that is non-empty, or from `start_latest`
  onwards when ongoing; otherwise empty.

All time questions reduce to range operators on these two columns:

- confirmed in year Y: `certain_period && Y`
- possibly active in year Y: `possible_period && Y` and not confirmed

Storing them (rather than computing in each query) keeps the uncertainty rules
in one place, makes them indexable (GiST), and means a hand-written replacement
query cannot get the semantics subtly wrong.

Known approximations, both on the cautious side (a fact is shown as possible,
never wrongly as confirmed):

- A row with a known start window and an unknown end has an empty
  `certain_period`. We do not know it lasted even a day past opening.
- A row that is still open but has no latest start date also has an empty
  `certain_period`: a stored column cannot depend on today's date. "Open today,
  opened before 1995" is entered with a latest start and is then certain from
  1995 onwards.

## 4. Names: primary and alias

`place_name.is_primary = false` marks an alias: a name in use alongside the
primary one (a nickname, a misspelling from a newspaper). The overlap constraint
covers primary names only. Search covers all names. This is also where
conflicting names go after a merge (§5), so no submitted name is ever discarded.

## 5. Merge

`merge_places(source, target, actor, note)` is one function, therefore one
transaction: every step commits or none does.

- Locks both place rows in id order (`FOR UPDATE`), so two opposite merges
  cannot deadlock; the second one waits, then fails because its source is no
  longer active.
- Review status: a rejected place takes no part in a merge, and an approved
  place is merged only into an approved one. A merge therefore never removes a
  place from public view and never publishes rejected content. The usual case,
  a contributor's pending duplicate folded into the approved record, is allowed.
- Writes the complete pre-merge state of the source to
  `place_merge.source_snapshot` (jsonb) before touching anything: the place row,
  names, addresses, types, submission links, collection rows, duplicate
  dismissals and subtype detail values.
- Names: identical rows dropped (a primary name is never dropped in favour of an
  alias); a primary name that conflicts with one of the target's is kept as an
  alias, and so is a source primary name with no certain period when the target
  has a primary name (undated, it cannot conflict, and it would otherwise
  compete with the target's name as the current name); the rest move unchanged.
- Addresses and types: identical rows dropped. The target is the canonical
  record, so where both are certain the target wins: an exact source row is
  trimmed to the part of its period the target does not cover (computed as a
  multirange difference, so a target row in the middle splits it in two), and is
  dropped only when nothing is left; an uncertain source row that conflicts is
  dropped. A source address for 1978–2000 next to a target address for 1949–1979
  therefore keeps 1979–2000.
- Submission and collection links are re-pointed; links that would become
  duplicates are removed (a collection note of the source is kept if the target
  row has none).
- "Not the same place" decisions about the source carry over to the target: the
  merge says they are one place, so the decision holds for the target too.
- Subtype detail rows move only if the target has none.
- A target with no dates at all inherits the source's lifetime (a target known
  only to be still open takes the dates of a source that is also still open).
- The source row stays, with `status = 'merged'` and `merged_into_id`, so old
  links resolve. Places previously merged into the source are re-pointed to the
  final target (chains stay one level deep).

A merged place is frozen, and only the function can merge:

- Triggers reject new or changed names, addresses, types, detail values,
  submission links, collection links and duplicate decisions on a merged place.
  They read the place's status with `FOR KEY SHARE`, so a statement that arrives
  while a merge is running waits for it and is then rejected, instead of leaving
  a row on the merged place.
- A trigger on `place` itself lets a row become `merged` only when the matching
  `place_merge` row exists, and lets a merged row change in no way except
  following its target. A merge cannot be faked, undone or redirected with a
  plain `UPDATE`.

There is no "unmerge". The snapshot makes a manual restore possible; building
the feature is out of scope.

## 6. Location

Coordinates live on `place_address`, not `place`, because a place can move and
the map must show it where it was in the selected year. `haversine_km` is a
hand-written SQL function (no PostGIS, as proposed). It is not index-assisted:
duplicate detection first narrows candidates by name similarity (trigram index)
and then applies distance, which is fine at pilot-city scale.

## 7. Moderation log partitioning

`moderation_log` is range-partitioned by year on `logged_at`; the primary key is
`(log_id, logged_at)` because a partitioned table's key must include the
partition key. Migrations create 2025–2027. A log year is the calendar year in
Ankara: every boundary is midnight in the named zone `Europe/Istanbul`, in the
migration, in the function that creates partitions and in the check that only
past years are detached, so they can never disagree.

No DEFAULT partition, deliberately. With one, rows for a missing year land in it
silently and creating that year's partition later fails until they are moved.
Without one, a missing year is a loud error at the first insert, and creating
the next partition is an explicit admin action, which is what we want to
demonstrate. Cost: if nobody creates the 2028 partition, review actions fail on
1 January 2028.

Detach keeps the data: the partition becomes a standalone table
`moderation_log_archive_<year>`, registered in `moderation_log_archive` and
readable through `read_moderation_log_archive(year)`. Only past years can be
detached.

## 8. Review workflow in the database

Places and submissions go `pending → approved | rejected`, once. Triggers
require a reviewer who is an active curator or admin, stamp `reviewed_at`, and
write the log entry. A row cannot be inserted already reviewed, and after the
decision its status, reviewer, timestamp and note cannot be changed. The
application cannot approve something without a log entry, and cannot forget the
role check.

A rejected place stays in the database as a record of the decision, but nothing
new is attached to it: a trigger on `submission_place` and `collection_place`
refuses a new link to a rejected place. Links made while the place was pending
remain and are never shown publicly.

## 9. Runtime DDL is whitelist-driven

Three features change the schema at runtime: subtype detail columns,
report materialized views, admin-managed indexes. In each, the
application passes only an id or a code. The identifier or definition that
reaches `EXECUTE` comes from a catalog table (`detail_field_catalog`,
`report_view`, `managed_index`) seeded by a migration, and identifiers are
quoted with `format('%I')`. Column names also pass a CHECK regex. The detail
table name is derived from `place_type.code`, which has its own CHECK, and a
second CHECK pins `place_type.detail_table` to exactly that derived name, so
the one identifier stored in a table the application does write cannot point
anywhere else. (It also means a type's code is fixed once it has detail
fields; its display name can still change.)

`set_place_detail` accepts a value only for an active place that has, or once
had, the type: a cinema that became an arcade still has a screen count. The
report view rows are returned as `json`, which keeps the view's column order,
so the page can render any view as a table without knowing its columns.

Consequence: the application must never INSERT or UPDATE those catalog tables.
Adding a new allowed field, view or index is a migration. In a production
deployment the application's database role would be denied write access to
them; we note this rather than build role separation.

Whether an index or view currently exists is read from the system catalogs
(`managed_index_status`, `report_view_status`), not stored in a flag that could
drift.

## 10. Reports follow the history, not the current values

The predefined report views and the trend report answer questions about the
past, so they read the history tables rather than `place_current`:

- The type trend counts a place, for each year, under the type and in the
  neighbourhood its history gives it in that year. A cinema that became an
  arcade in 2010 is a cinema until then; counted by its current type it would
  be an arcade for all twenty years and the decline of cinemas would not show.
  In the year of a change the place counts under both types.
- A place is confirmed in a year when its lifetime, its type and its address are
  all certain in that year, and possible otherwise. The two counts are separate:
  possible does not include confirmed.
- "Ankara's closed cinemas" lists every period in which a public place was a
  cinema and that has ended, whether the place closed or carried on as something
  else, under the name and in the neighbourhood it had as a cinema.
- "The last 20 years" ends with the current year in Europe/Istanbul, the same
  clock the log partitions use, so the reports do not depend on the session's
  time zone.

## 11. Things we chose not to do

- No ORM, no PostGIS, no soft-delete columns beyond `status = 'merged'`.
- No audit trail of edits to history rows (only review and merge are logged).
- No full-text search; trigram similarity covers misspelled names, which is the
  actual problem with submitted place names. Names are compared through
  `search_key(name)`, a small immutable function that lowercases and folds the
  Turkish letters (İ, I, ı → i; ç, ş, ğ, ü, ö → c, s, g, u, o), because the
  database's `lower()` does not pair I with ı and people type "kizilay" for
  "Kızılay". The trigram index is built on the same expression.
- `place_current` is a plain view (three LATERAL lookups per place). If it shows
  up in `EXPLAIN` as a problem it can become a materialized view; not before.
