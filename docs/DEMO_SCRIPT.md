# Demo script

A walk through all 14 functionalities with the demo data, in an order that
tells one story: a visitor explores, a contributor adds, a curator reviews and
merges, an administrator maintains.

Before starting:

```
python scripts/dbtool.py reset
flask --app app run --debug
```

Open <http://127.0.0.1:5000>. Every demo account has the password `demo1234`.
The numbers in brackets are the functionality numbers of the proposal. Place
ids are the ones a fresh reset produces.

## Part 1 — Visitor (not logged in)

### Search [3]

1. Open **Search**. With no filters the public places are listed.
2. Search for the name `Mehtap Sineması`. The result is **Mehtap Sinemaları**,
   with a note that the match was on a former name: the search reads every name
   row of a place, not only the current one.
3. Search for `KIZILAY`. Both **Kızılay Sanat Sineması** and **Kızılay Oyun
   Cenneti** are found although the query has no Turkish letters: names are
   compared through `search_key()`.
4. Search for `Karanfil Kitabvi` (misspelled). Trigram similarity still finds
   the Karanfil bookstores.
5. Clear the name, choose type **Cinema**, neighbourhood **Kızılay**, year
   `1985`. Five places are found (the type filter also matches places that were
   a cinema at some time, such as the game arcade **Gökkuşağı Oyun Salonu**).
   Each result carries a badge: *confirmed* when the place certainly existed in
   1985, *possible* when only its uncertain bounds cover that year; here all
   five are confirmed.
6. Change the year to `2024`: only **Kızılay Sanat Sineması** is left.

### Map with year selector [4]

1. Open **Map**. The slider runs from 1940 to the current year.
2. Set the year to `1960`, then `1985`, then `2024`. The count line under the
   slider changes (5 confirmed, 6 possibly active in 1960; 21 and 4 in 1985;
   31 and 1 in 2024), and the table below the map lists the same places. Filled
   markers are confirmed, hollow dashed markers are possibly active.
3. Click a marker: the popup shows the name, type and address the place had *in
   that year* and links to its page.
4. Choose the type **Cinema** and move the slider from 1985 towards today to
   watch the cinemas disappear (11 confirmed in 1985, 5 in 2010, 1 in 2020).

### Place timeline [5]

1. Open **Çınar Pasajı** (`/places/6`). The timeline shows one place with two
   lives: *Çınar Sinemaları*, a cinema, from 1987 until September 2010, and
   *Çınar Pasajı*, a shopping passage, since then. The address row spans both.
2. Open **Mehtap Sinemaları** (`/places/2`). Its rows are marked *uncertain*:
   the dates are stored as earliest and latest bounds, and the bars are drawn
   hatched. The older name *Mehtap Sineması* and the newer one overlap in the
   years where it is not known which was in use — allowed, because the overlap
   constraint applies only to what is certain.
3. Open **Dünya Plak** (`/places/26`). The section *Records merged into this
   place* lists a record that was merged into it; its name survives as the alias
   *Plak Dünyası*. Opening the old address `/places/27` redirects here.
4. Further down any place page: its approved memories and sources.

### Reports [12]

1. Open **Reports** and choose the neighbourhood **Kızılay**.
2. The summary answers the proposal's question — which place types declined
   over the last 20 years: bookstores went from 7 to 0, cinemas from 6 to 1,
   while cafés grew from 3 to 8 (first and last year of the table). The chart draws confirmed counts solid and
   confirmed-plus-possible dashed; the table below gives every year.
3. *Most remembered places* ranks places by approved submissions, by kind.
4. *Places without a verified source* lists public places that have no approved
   photo, document or newspaper clipping.

### Collections [13, public side]

1. Open **Collections**: two published collections, and the published report
   **Ankara's closed cinemas**.
2. Open the report. It is a materialized view; each row is a period in which a
   place was a cinema and which has ended, under the name and in the
   neighbourhood it had then.

## Part 2 — Contributor (`contributor` / `demo1234`)

### Registration [9]

1. Open **Register**, fill in a username, an e-mail address and a password
   twice, and note that the account starts as a contributor. Register again
   with the username `admin`: the database's unique index refuses it and the
   form says "That username is already taken." Log out and log in as
   `contributor`.

### Add a place [2]

1. **Add a place**. Name `Deneme Sineması`, type Cinema, neighbourhood Kızılay,
   pick a point on the map (or type a latitude and longitude).
2. For the lifetime choose **Uncertain dates**: started no earlier than
   `1970-01-01` and no later than `1975-12-31`, ended no earlier than
   `1995-01-01` and no later than `1999-12-31`. Tick *Use the lifetime for the
   name, address and type periods below* and press **Add the place**. (Without
   it the name, address and type each need a period of their own; a period
   left empty is refused with a readable message.)
3. The place is created *pending*: visible to its creator and to curators, not
   to the public. It appears under **My places**.
4. The save leads to the place's **Edit** page. The first name is certainly in
   use from `1975-12-31` (the latest possible start) until `1995-01-01` (the
   earliest possible end). Under *Add a name* enter `Deneme Sinemaları` with
   the exact period `1996-01-01` – `1999-01-01`: accepted, it lies outside that
   certain stretch. Now add a third primary name `Deneme Sineması Salonu` with
   the exact period `1985-01-01` – `1995-01-01`: the exclusion constraint
   refuses two certain primary names at the same time, and the form says "This
   place already has a primary name that is certain in that period." The
   entered values stay in the form. Tick *This is an alias* and it is
   accepted.
5. Under *Details of a cinema* fill in the number of screens and the seat
   capacity and press **Save details** — these fields exist because the type
   *Cinema* has them (see Part 4).

### Submit a memory [10]

1. **Submit a memory** (in the navigation; the page is titled *Submit a memory
   or source*). Kind *Memory*, a title, some text. In the place picker search
   for `Kervan` and choose **both** Kervan Kahvesi records (Kızılay and
   Demetevler): one submission can be about several places.
2. Press **Submit**. It is listed under **My submissions** as *pending*.
3. Try to submit with neither text nor a file: the database's CHECK refuses it
   ("A submission needs a text, an uploaded file, or both.") and the title
   stays in the form.

## Part 3 — Curator (`curator` / `demo1234`)

### Moderation queue [11]

1. Open **Moderation**. Pending submissions and pending places are listed
   oldest first; the submission and the place from Part 2 are among them.
2. Approve the memory with a note. Approve *Deneme Sineması*.
3. *Recent decisions* at the bottom shows both entries: the triggers wrote them
   to the moderation log; the application only ran one UPDATE each.
4. Use the browser's back button and submit the same approval again: the
   database answers "Submission was already reviewed; a decision cannot be
   made twice." (for the place: "Place was already reviewed; ...").
5. The pending cinema **Doruk Sineması** is in the queue too. Leave it pending
   for Part 4.

### Duplicate candidates [6]

1. Open **Duplicates**. With the default thresholds (similarity 0.5, distance
   0.5 km) two pairs are proposed: **Gül Pastanesi / Gül Pastane** (the second
   is still pending, which the list shows) and **Karanfil Kitabevi / Karanfil
   Kitap Evi**.
2. What is *not* listed is as important:
   - the two **Kervan Kahvesi** records have identical names but are almost
     6 km apart;
   - **Kahve Durağı** and **Atölye 12 Kafe** share an address but their names
     have nothing in common;
   - **Tunalı Kahve Evi / Tunalı Kafe** were marked "not duplicates" earlier.
3. Set the minimum similarity to `0.35` and press **Filter**: many pairs of
   different cinemas and bookstores appear, only because they share the word
   *Sineması* or *Kitabevi* (the *Matching names* column shows which former
   names matched). Set the distance to `10` km with similarity `0.9`: the
   Kervan pair appears. Both conditions matter.

### Merge [7]

1. Back at the defaults, **Compare** Karanfil Kitabevi with Karanfil Kitap Evi
   (`/duplicates/9/10`). The page shows both records side by side with their
   names, addresses, types and counts.
2. Under **Merge Karanfil Kitap Evi into Karanfil Kitabevi** add a note and
   press **Merge #10 into #9**.
3. The merge page lists what happened to every row of the merged record: its
   name is demoted to an alias, its address and type are dropped because the
   target already has them (the outcomes can also be moved or trimmed, with
   the period that was kept). The complete previous state, including the
   moved submission, is kept as a snapshot.
4. Open `/places/10`: it redirects to `/places/9`, which now lists the merged
   record under *Records merged into this place* and carries its names and
   submission.
5. Open **Duplicates** again: the pair is gone. Open **Merges** for the
   history (the demo data already holds one merge, Plak Dünyası into Dünya
   Plak).
6. Compare Gül Pastanesi with Gül Pastane (`/duplicates/42/43`) and try to
   merge the approved record *into* the pending one (**Merge #42 into #43**):
   the database refuses ("An approved place cannot be merged into a pending
   one; ..."), because that would take approved data out of public view. The
   other direction (**Merge #43 into #42**) is allowed.

### Collections [13, curator side]

1. Open **Collections → Manage**. *Record shops (draft)* is not published.
2. Open it by its title. It already holds the three record shops (Ulus Plak
   Pasajı, Dünya Plak and Plak Durağı). Under *Add places* search for
   `Çınar Pasajı`, choose it, add a note and press **Add to collection**; add
   it a second time: the primary key refuses the duplicate ("That place is
   already in the collection.").
3. Back on **Manage collections**, press **Publish**. The collection now
   appears on the public list, and the publication is in the moderation log
   (visible under **Log partitions** in Part 4).

## Part 4 — Administrator (`admin` / `demo1234`)

### Users and roles [9]

1. Open **Users**. Change `burak` from contributor to curator (choose the
   role and press **Change**). **Deactivate** and **Activate** an account.
   `kemal` is deactivated and cannot log in ("This account has been
   deactivated.").
2. Demote `deniz` to curator, then try to demote `admin`: the last active
   administrator cannot be removed ("Nothing was changed. The user already has
   that role, or is the last active admin and cannot be demoted."). Promote
   `deniz` back to admin.

### Place types and detail fields [8]

1. Open **Place types** and add the type `Bowling alley` (code `bowling`). A
   code such as `Bad Code` is refused with a readable message.
2. Back in the list, **Open** *Theatre*. It has no detail fields. *Add a field*
   offers only the entries of the predefined list; choose **Seat capacity
   (integer)** and press **Add field**. The database function creates the
   table `place_detail_theatre` with that column — the column name comes from
   the catalog, never from the form. Adding it again is refused.
3. Open the edit page of a theatre (for example Küçük Tiyatro, `/places/39`):
   under *Details of a theatre* the new field is there. Enter a value, press
   **Save details** and see it under *Details* on the place page.
4. Open **Cinema**: its two fields were added the same way.

### Report views [13, admin side]

1. Open **Report views**. *Ankara's closed cinemas* is published; *Place types
   per neighbourhood* is not.
2. Log in as `curator` in another browser (or log out and in), approve
   **Doruk Sineması** in the moderation queue, and look at the public report:
   it is not there, because a materialized view is a stored result.
3. As admin, press **Refresh** on the view; Doruk Sineması now appears, and so
   does Deneme Sineması from Part 2, which was approved after the view was
   last computed. Pressing **Publish** on a published view is refused with a
   readable message.
4. Press **Publish** on the second view (`CREATE MATERIALIZED VIEW` from the
   predefined definition), open it from **Collections**, then press **Drop**.

### Log partitions [14]

1. Open **Log partitions**. The moderation log has one partition per year
   (2025, 2026 and 2027 at the start), each with its row count; everything
   done in Parts 2–4 is in the current year's partition and in the live log
   listed below. Try to create 2027 again: it already exists and the database
   says so.
2. Press **Create partition** for the year the form proposes (the first year
   that has none, 2028).
3. Press **Detach and archive** on the 2025 partition. It leaves the live log
   — filter the log by 2025 to see it is empty — and becomes an archive table
   (`moderation_log_archive_2025`), still readable through its **Read
   archive** link.
4. Try to detach the current year: only past years can be archived ("Only past
   years can be archived (<year> is current or future).").

### Indexes and query plans [14]

1. Open **Indexes**. Four indexes on frequently searched columns are listed,
   none created.
2. Each has two query plans. With the few dozen rows of the demo data the
   planner chooses a sequential scan either way (the first plan). The second
   plan, with sequential scans discouraged, shows whether an index *can* serve
   the query: without the index it is still a sequential scan.
3. Press **Create** on `idx_place_name_trgm` (trigram index for name search).
   Its size appears (40 kB). The first plan is still a sequential scan on
   `place_name`; the second plan is now a bitmap heap scan fed by a BitmapOr of
   two bitmap index scans on `idx_place_name_trgm`, one for the trigram match
   and one for the `LIKE` pattern.
4. Press **Drop**: both plans return to a sequential scan. Creating it twice,
   or dropping one that does not exist, is refused by the database with a
   readable message.

## Part 5 — Under the surface [1]

Things worth showing in `psql` or pgAdmin while the application runs:

- `\d place_name` — the six period columns, the two generated ranges, the
  CHECK and the EXCLUDE constraint.
- `\d+ moderation_log` — the partitions; `\dt moderation_log*` — the archive
  table `moderation_log_archive_2025` after step 3 above.
- `SELECT * FROM place_merge;` — the snapshots of the merges, including the
  ones made in Part 3.
- `\d place_detail_theatre` — the table created by adding a field.
- `app/sql/` — every statement used above, one file each, indexed in
  `docs/QUERY_CATALOG.md`.

`python scripts/dbtool.py reset` restores the starting state.
