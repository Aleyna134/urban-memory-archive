# Project Proposal

Gazi University · Engineering Faculty · Computer Engineering Department
CENG454 Database Applications · 29.10.2026

## Group Members

- 22118080088 — Aleyna Karaağaç
- 23118080013 — Irmak Su Yıldız

## Project Title

Urban Memory Archive Management System

## Project Summary

The proposed system is a database-backed archive management system that records
places in a city that have disappeared, closed or changed over time, such as
bookstores, cinemas, cafés and arcades, together with the memories, photographs
and documents attached to them. Contributors submit places and sources; curators
review submissions, verify sources, detect duplicate records and merge them. The
system allows users to explore how the city's places have changed over time.
Ankara is used as the pilot city.

The core database problem is temporal and multi-source. A place can change its
name, address and type over the years, so these attributes are stored with
validity periods rather than single values. Historical dates are often uncertain
("opened sometime in the 1980s"); such dates are stored with earliest and latest
possible bounds and kept separate from exactly known periods, so integrity
constraints are applied only where the data is certain. The same place is often
submitted under different names, so the system proposes likely duplicates using
name similarity and geographic distance, and curators merge them in a single
transaction. A map view with a year selector shows which places existed, or may
have existed, in a chosen year and reports answer questions such as "which place
types declined in a neighbourhood over the last 20 years?".

## Technologies to Be Used

| Layer | Technology | Purpose |
| --- | --- | --- |
| Database | PostgreSQL 16 | Main relational database; range types (daterange), constraints, views and materialized views, triggers, stored functions, table partitioning |
| Database extensions | pg_trgm, btree_gist | Name similarity for duplicate detection; btree_gist for exclusion constraints that combine a place ID with a date range |
| Geographic queries | Hand-written SQL distance function (haversine) on latitude/longitude columns | Distance between places for duplicate detection and map queries |
| Backend language | Python 3.12 | Application logic |
| Database driver | psycopg 3 | Executes hand-written SQL; no ORM layer |
| Web framework | Flask | HTTP routing and server-side page rendering |
| GUI | HTML, CSS, JavaScript, Jinja2 templates | Forms, lists, curator panel, admin panel, reports |
| Map | Leaflet.js with OpenStreetMap tiles | Map of places with a year selector; data comes from our own SQL queries as JSON |
| Tools | Git, GitHub, pgAdmin (only for inspecting data, not for generating queries) | Version control and database inspection |

## Scope of the Project and Work Plan

The system consists of 14 functionalities, classified by their SQL operation
categories (DQL, DML, DDL) and assigned to the responsible group members.

| # | Functionality | SQL category | Owner |
| --- | --- | --- | --- |
| 1 | Database schema setup: tables, keys, CHECK and EXCLUDE constraints, triggers, stored functions, partitioned log table | DDL | Both |
| 2 | Add and edit a place with its type, location and name history; exactly known periods are stored as validity ranges, uncertain dates as earliest and latest possible bounds | DML | Yıldız |
| 3 | Search places by current or former name, type, neighbourhood and year | DQL | Yıldız |
| 4 | Map view with year selector: show confirmed and possibly active places for a chosen year, based on exact validity periods and uncertain date bounds | DQL | Yıldız |
| 5 | Place timeline page: every name, address and type change of one place in order | DQL | Yıldız |
| 6 | Duplicate candidate detection: places with similar names close to each other | DQL | Yıldız |
| 7 | Merge duplicate place records by transferring related references and recording the merge within a single database transaction | DML | Both |
| 8 | Manage place types; add a field from a predefined list to a subtype detail table (e.g. screen count for cinemas); column names are never taken from free user input | DML, DDL | Yıldız |
| 9 | User registration and role management (contributor, curator, admin) | DML, DQL | Karaağaç |
| 10 | Submit a memory or source (oral account, photo, document, newspaper clipping) and link it to places | DML | Karaağaç |
| 11 | Moderation queue: list pending submissions, approve or reject them | DQL, DML | Karaağaç |
| 12 | Reports: place-type trends per neighbourhood over the last 20 years, most remembered places, places with no verified source | DQL | Karaağaç |
| 13 | Collections: curators create collections and add places to them; admin publishes and refreshes predefined report views (e.g. "Ankara's closed cinemas") | DML, DDL, DQL | Karaağaç |
| 14 | Admin maintenance: the moderation log is partitioned by year; create the next year's partition, detach an old partition on admin request and keep it viewable as an archive table, create or drop indexes on frequently searched columns | DDL | Karaağaç |

The work is divided by functionality. Irmak Su Yıldız is responsible for place
management, historical records, map visualization and duplicate detection
(functionalities 2–6 and 8), while Aleyna Karaağaç handles user contributions,
moderation, reporting and administration (functionalities 9–14). Database schema
design (functionality 1), duplicate record merging (functionality 7),
integration, testing and the final report are shared responsibilities. Each
member develops the SQL queries, backend logic and GUI for their assigned
functionalities, covering DQL, DML and DDL operations.
