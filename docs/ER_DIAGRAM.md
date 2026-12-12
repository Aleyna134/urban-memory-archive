# Entity–relationship diagram

The diagram shows the tables created by `db/migrations/` as they exist in the
database. It renders on GitHub and in any Mermaid viewer.

Four tables carry a period (`place`, `place_name`, `place_address`,
`place_type_assignment`). Each stores it in the same six columns —
`valid_period`, `start_earliest`, `start_latest`, `end_earliest`, `end_latest`,
`is_ongoing` — and derives two generated columns from them, `possible_period`
and `certain_period`. To keep the diagram readable these eight columns are
shown once, on `place`, and as a single `period` line on the other three.
`docs/SCHEMA_DECISIONS.md` explains the model.

```mermaid
erDiagram
    app_user {
        bigint user_id PK
        text username
        text email
        text password_hash
        text role
        boolean is_active
        timestamptz created_at
    }
    neighbourhood {
        bigint neighbourhood_id PK
        text district
        text name
    }
    place_type {
        bigint place_type_id PK
        text code
        text name
        name detail_table
        boolean is_active
    }
    place {
        bigint place_id PK
        text status
        bigint merged_into_id FK
        text review_status
        bigint reviewed_by FK
        timestamptz reviewed_at
        text description
        bigint created_by FK
        timestamptz created_at
        timestamptz updated_at
        daterange valid_period
        date start_earliest
        date start_latest
        date end_earliest
        date end_latest
        boolean is_ongoing
        daterange possible_period "generated"
        daterange certain_period "generated"
    }
    place_name {
        bigint place_name_id PK
        bigint place_id FK
        text name
        boolean is_primary
        bigint created_by FK
        timestamptz created_at
        daterange period "the eight period columns"
    }
    place_address {
        bigint place_address_id PK
        bigint place_id FK
        text address_text
        bigint neighbourhood_id FK
        float8 latitude
        float8 longitude
        bigint created_by FK
        timestamptz created_at
        daterange period "the eight period columns"
    }
    place_type_assignment {
        bigint place_type_assignment_id PK
        bigint place_id FK
        bigint place_type_id FK
        bigint created_by FK
        timestamptz created_at
        daterange period "the eight period columns"
    }
    detail_field_catalog {
        bigint field_id PK
        text column_name
        text data_type
        text label
    }
    place_type_detail_field {
        bigint place_type_id PK, FK
        bigint field_id PK, FK
        bigint added_by FK
        timestamptz added_at
    }
    place_detail_cinema {
        bigint place_id PK, FK
        integer screen_count
        integer seat_capacity
    }
    submission {
        bigint submission_id PK
        bigint submitted_by FK
        text kind
        text title
        text body
        text file_path
        date source_date_earliest
        date source_date_latest
        text status
        timestamptz submitted_at
        bigint reviewed_by FK
        timestamptz reviewed_at
        text review_note
    }
    submission_place {
        bigint submission_id PK, FK
        bigint place_id PK, FK
    }
    collection {
        bigint collection_id PK
        text title
        text description
        bigint created_by FK
        timestamptz created_at
        boolean is_published
        timestamptz published_at
    }
    collection_place {
        bigint collection_id PK, FK
        bigint place_id PK, FK
        bigint added_by FK
        timestamptz added_at
        text note
    }
    duplicate_dismissal {
        bigint place_a_id PK, FK
        bigint place_b_id PK, FK
        bigint dismissed_by FK
        timestamptz dismissed_at
    }
    place_merge {
        bigint merge_id PK
        bigint source_place_id FK
        bigint target_place_id FK
        bigint merged_by FK
        timestamptz merged_at
        text note
        jsonb source_snapshot
    }
    moderation_log {
        bigint log_id PK
        timestamptz logged_at PK
        bigint actor_id FK
        text action
        text target_kind
        bigint target_id
        text note
    }
    moderation_log_archive {
        integer log_year PK
        name table_name
        bigint detached_by FK
        timestamptz detached_at
    }
    managed_index {
        text index_code PK
        name index_name
        name table_name
        text definition
        text description
    }
    report_view {
        text view_code PK
        name view_name
        text title
        text definition
        timestamptz last_refreshed_at
    }

    place ||--o{ place_name : "is called"
    place ||--o{ place_address : "is located at"
    place ||--o{ place_type_assignment : "is of type"
    place_type ||--o{ place_type_assignment : "classifies"
    neighbourhood ||--o{ place_address : "contains"
    place |o--o{ place : "merged into"
    place ||--o| place_detail_cinema : "has details"
    place_type ||--o{ place_type_detail_field : "has field"
    detail_field_catalog ||--o{ place_type_detail_field : "offered as"
    submission ||--o{ submission_place : "is about"
    place ||--o{ submission_place : "is remembered in"
    collection ||--o{ collection_place : "lists"
    place ||--o{ collection_place : "appears in"
    place ||--o{ duplicate_dismissal : "pair member"
    place ||--o{ place_merge : "source or target"
    app_user ||--o{ place : "creates, reviews"
    app_user ||--o{ submission : "submits, reviews"
    app_user ||--o{ collection : "creates"
    app_user ||--o{ place_merge : "performs"
    app_user ||--o{ duplicate_dismissal : "decides"
    app_user ||--o{ moderation_log : "acts"
    app_user ||--o{ moderation_log_archive : "detaches"
    app_user ||--o{ place_type_detail_field : "adds"
```

## Notes on the diagram

- `moderation_log` is partitioned by range on `logged_at`, one partition per
  calendar year (`moderation_log_2025`, …), which is why `logged_at` is part of
  its primary key. A detached year lives on as an ordinary table recorded in
  `moderation_log_archive`.
- `place_detail_cinema` is the one detail table that exists from the start.
  Others are created at run time as `place_detail_<type code>` when an
  administrator adds the first field to a type; each has `place_id` as primary
  and foreign key and one column per field chosen from `detail_field_catalog`.
- `place_name`, `place_address`, `place_type_assignment`, `collection_place`
  and `place_type_detail_field` also reference `app_user` (who created the
  row); those lines are left out to keep the picture legible.
- `managed_index` and `report_view` are whitelists: the only indexes and
  materialized views that can be created or dropped from the application are
  the ones listed there.
- `duplicate_dismissal` stores each pair once, smaller id first.
