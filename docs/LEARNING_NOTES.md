# Learning Notes

🇬🇧 **English** | 🇹🇷 [Türkçe](LEARNING_NOTES.tr.md)

These notes turn this project into a course. Each lesson lists the topics to learn, the pitfalls that are easy to miss, and a few questions to check yourself. New lessons are added as the project moves forward.

**How to study:** read the key points, run the linked SQL in a throwaway database, answer the check questions **before** you open the answers, and come back a week later to answer them again.

## Contents

1. [Performance basics: what "slow" means](#1-performance-basics-what-slow-means)
2. [Test data at a realistic size](#2-test-data-at-a-realistic-size)
3. [Reading a query plan with EXPLAIN ANALYZE](#3-reading-a-query-plan-with-explain-analyze)
4. [Measuring latency: percentiles](#4-measuring-latency-percentiles)
5. [Finding slow queries with pg_stat_statements](#5-finding-slow-queries-with-pg_stat_statements)
6. [Fixing with indexes, without stopping the application](#6-fixing-with-indexes-without-stopping-the-application)
7. [A live incident: a session that blocks the others](#7-a-live-incident-a-session-that-blocks-the-others)
8. [Preventing it: time limits per role](#8-preventing-it-time-limits-per-role)

---

## 1. Performance basics: what "slow" means

**Files:** [`sql/02_database.sql`](../sql/02_database.sql), [`sql/03_schema.sql`](../sql/03_schema.sql), [`sql/04_privileges.sql`](../sql/04_privileges.sql)

**Key points**

- **Latency:** how long one query takes. **Throughput:** how many queries are finished per second. A query that takes 30 ms looks fine alone; called 200 times a second, it keeps the server busy.
- **Average vs. p95:** p95 is the time that 95% of the calls stay under. The average hides the slow calls; p95 shows what the unlucky users feel. p99 is the same idea for 99%.
- p95 is a **performance** metric. RPO and RTO (project 2) are **recovery** metrics. Do not mix them.
- **Sequential scan:** reads the whole table, row by row. **Index scan:** uses an index to jump to the matching rows, like the index at the back of a book.
- PostgreSQL creates an index automatically for a `PRIMARY KEY` and a `UNIQUE` constraint, **but not for a `FOREIGN KEY` column**. In this project, `orders.customer_id` and `order_items.order_id` have no index, on purpose.
- An **id** is the unique number of a row. The **sequence** (identity) hands out those numbers. An **index** is a separate structure that makes searching fast. A primary key creates a unique index on the id, but the id itself is not an index.

**Pitfalls**

- ⚠️ "The database is slow" is not a diagnosis. Ask: which query, how slow (a number), since when, compared with what?
- ⚠️ A foreign key checks that the parent row exists. It does not make queries by that column fast.
- ⚠️ `CREATE DATABASE` cannot run inside a transaction block. Run it on its own.
- ⚠️ Check the database name on the Query Tool tab before you run a file. A file run in `postgres` instead of `shop_perf` creates the whole schema and data there. To clean up, check `current_database()` first, then run `DROP SCHEMA app CASCADE;` in the wrong database.

<details>
<summary>Check yourself</summary>

1. 100 calls of a query: 94 take 5 ms, 6 take 900 ms. Which number shows the problem better, the average or p95?
   → p95. The average is about 59 ms and looks acceptable; p95 is 900 ms, because more than 5% of the calls are slow.
2. Which columns of `app.orders` have an index right after `03_schema.sql`?
   → Only `id`, through the primary key. `customer_id` has none.
3. A colleague says: "`customer_id` is a foreign key, so it is indexed." Is this right?
   → No. PostgreSQL indexes primary keys and unique constraints automatically, not foreign key columns.

</details>

---

## 2. Test data at a realistic size

**File:** [`sql/05_load_data.sql`](../sql/05_load_data.sql)

**Key points**

- Small tables are always fast: 1,000 rows fit in a few pages, and a sequential scan costs almost nothing. Performance problems only become visible at a realistic size. Here: 1,000,000 orders and 2,500,000 items, about 316 MB.
- The data is **deterministic** (no `random()`, no `now()`), so every rebuild gives the same rows and the same query results.
- The order totals are calculated **inside the `INSERT`**. An `UPDATE` afterwards would rewrite 1,000,000 rows and leave 1,000,000 dead tuples behind (project 1, lesson 9).
- `VACUUM (ANALYZE)` after a large load refreshes the **planner statistics** (how many rows, which values) and builds the **visibility map**, which index-only scans need later.

**Pitfalls**

- ⚠️ Without fresh statistics, the planner guesses the row counts and can choose a bad plan. Run `ANALYZE` after every large load.
- ⚠️ `VACUUM` cannot run inside a transaction block. pgAdmin sends a multi-statement run as one transaction, so run `VACUUM` on its own.
- ⚠️ The total formula assumes that order ids start at 1. It only works on new, empty tables.

<details>
<summary>Check yourself</summary>

1. Why does the project load 1,000,000 orders instead of 1,000?
   → On a small table, even a full scan is fast, so a missing index cannot be seen or measured.
2. What would `UPDATE app.orders SET total_amount = ...` on every row leave behind?
   → 1,000,000 dead tuples: PostgreSQL writes a new row version and keeps the old one until VACUUM.
3. What does the planner use to estimate how many rows a filter returns?
   → The statistics that `ANALYZE` collects.

</details>

---

## 3. Reading a query plan with EXPLAIN ANALYZE

**File:** [`sql/06_explain_baseline.sql`](../sql/06_explain_baseline.sql)

**Key points**

- `EXPLAIN` shows the **plan** that the planner chose and its **estimates**. `EXPLAIN ANALYZE` **runs** the query and adds what really happened. `BUFFERS` adds how many 8 kB pages were touched.
- A plan is a tree. Read it **from the innermost node outwards**: the most indented node runs first and passes its rows up.
- In each node, compare `rows=` in the estimate `(cost=...)` with `rows=` in `(actual ...)`. A large difference means the statistics are wrong or missing.
- **`Rows Removed by Filter`**: rows that were read and thrown away. A large number next to a small result is the sign of a missing index.
- **Buffers:** `shared hit` = pages found in PostgreSQL's memory, `shared read` = pages that had to come from the operating system. Their sum is the work done. In this project the sums are fixed (8,475 pages for `orders`), while the times change from run to run.
- **Parallel plans:** `Gather` collects the rows of several workers. With `loops=3`, `rows` and `Rows Removed by Filter` are **averages per loop**: multiply by 3 for the total.
- `cost` is in the planner's own units, not milliseconds. Use it to compare plans, not as a time.

**Pitfalls**

- ⚠️ `EXPLAIN ANALYZE` really executes the statement. An `EXPLAIN ANALYZE DELETE ...` deletes. Wrap data-changing statements in `BEGIN; ... ROLLBACK;`.
- ⚠️ The first run can be slower, because the pages are not in memory yet. Run twice and record the second run, or record both and say which is which.
- ⚠️ Execution time alone does not explain anything. Buffers and `Rows Removed by Filter` show **why** a query is slow.

<details>
<summary>Check yourself</summary>

1. A parallel seq scan shows `Rows Removed by Filter: 333317` and `loops=3`. About how many rows were thrown away in total?
   → About 1,000,000 (333,317 × 3): every row of the table except the 50 that matched.
2. A plan reads 20,834 pages to return 3 rows. How much data is that, roughly?
   → 20,834 × 8 kB ≈ 163 MB, the whole `order_items` table.
3. Why is `EXPLAIN ANALYZE DELETE FROM app.orders WHERE ...` dangerous?
   → ANALYZE executes the statement, so the rows are really deleted, unless it runs inside a transaction that is rolled back.

</details>

---

## 4. Measuring latency: percentiles

**Files:** [`sql/07_latency_setup.sql`](../sql/07_latency_setup.sql), [`sql/08_measure_latency.sql`](../sql/08_measure_latency.sql)

**Key points**

- One `EXPLAIN ANALYZE` is **one** call. A latency target is about **many** calls, so measure a few hundred and look at the distribution.
- **Percentile = a position in the sorted list.** Sort all durations from fastest to slowest; p95 is the value at position 95 of 100.
  - **p50** (median): a typical call.
  - **p95, p99**: the slow tail, what the unlucky users feel.
  - **max** (p100): the single slowest call. Useful to see, but one outlier can move it.
- Any percentile can be calculated (p90, p97, p99.9). In practice teams watch **p50, p95 and p99**, and agree on a target such as "p95 under 100 ms".
- A high percentile needs enough calls. With 100 calls, p99 rests on one or two values; with 200 calls, on two or three.
- `clock_timestamp()` gives the real time at each call. `now()` stays the same for the whole transaction, so it cannot time anything inside one transaction.
- These are **server-side** times. A user also waits for the network and the application.

**Pitfalls**

- ⚠️ Do not judge by the average. A few very slow calls hide inside a fine-looking average.
- ⚠️ Compare measurements only when they were made the same way: same queries, same number of calls, same parameters, same machine.
- ⚠️ Label every measurement (`before_index`, `after_index`). A number without a label cannot be compared later.

<details>
<summary>Check yourself</summary>

1. 200 calls are sorted from fastest to slowest. At which position is p95?
   → Position 190: 95% of 200.
2. p50 is 30 ms and p99 is 35 ms. What does that say about the calls?
   → The durations are very even: almost every call takes about the same time. The problem, if any, is the work every call does, not a few unlucky calls.
3. Why does `now()` not work for timing a call inside a procedure?
   → It returns the start time of the transaction, which is the same for every call in it. `clock_timestamp()` returns the real time.

</details>

---

## 5. Finding slow queries with pg_stat_statements

**Files:** [`sql/09_pg_stat_statements.sql`](../sql/09_pg_stat_statements.sql), query D in [`sql/06_explain_baseline.sql`](../sql/06_explain_baseline.sql)

**Key points**

- In a real incident, nobody gives you the slow queries. `pg_stat_statements` is the first place to look: it answers "which queries cost the server the most time?" `EXPLAIN ANALYZE` comes second and answers "why is this query slow?"
- It keeps one row per **query shape**: the values are replaced by `$1`, `$2`, ... So 200 calls for 200 different customers are one row with `calls = 200`.
- Sort by **`total_exec_time`** (calls × mean time) to find what costs the server the most. A 1 ms query called a million times can cost more than a 5-second report that runs once a day.
- `shared_blks_hit + shared_blks_read` divided by `calls` gives the **pages per call**. If it is close to the size of a table, every call reads that table completely.
- The extension must be loaded when the server **starts** (`shared_preload_libraries`), so turning it on needs one restart. Then `CREATE EXTENSION` in each database where you want to read the view.
- `pg_stat_statements.track = 'all'` also counts statements that run **inside** functions and procedures. With the default, `'top'`, only the `CALL` would be listed. The `toplevel` column tells them apart.
- `pg_stat_statements_reset()` starts the counters from zero. Reset before a measurement, so that old statements do not mix in.

**Pitfalls**

- ⚠️ `ALTER SYSTEM` changes the whole server, not one database, and stays after a restart (`postgresql.auto.conf`). Check the current value first: setting `shared_preload_libraries` replaces the list, so an existing entry would be lost.
- ⚠️ A restart closes every connection. On a shared server, plan it and tell the other users.
- ⚠️ The `CALL` row contains the time of every statement inside it. Do not add it to the other rows; that counts the same time twice.
- ⚠️ The counters grow from the last reset. Without the reset time, "1,000 calls" has no meaning: 1,000 per minute or per month?

<details>
<summary>Check yourself</summary>

1. Query X takes 2 ms and is called 50,000 times a day. Report Y takes 30 s and runs once a day. Which one costs the server more time?
   → X: 50,000 × 2 ms = 100 s a day, Y = 30 s. Sort by total time, not by mean time.
2. Why does turning on `pg_stat_statements` need a restart, while `pg_stat_statements.track` does not?
   → The library must be loaded when the server starts (`shared_preload_libraries`). `track` is a normal setting of the already loaded library.
3. `pages_per_call` of a query is 20,834. What does that say, with the table sizes of this project?
   → Every call reads the whole `order_items` table (20,834 pages): its filter column has no index.

</details>

---

## 6. Fixing with indexes, without stopping the application

**File:** [`sql/10_create_indexes.sql`](../sql/10_create_indexes.sql)

**Key points**

- **Start with the cause that costs the most.** `pg_stat_statements` put queries C and B on top, and both read `order_items` completely because `order_items.order_id` has no index. One index fixes the biggest part of both.
- **`CREATE INDEX CONCURRENTLY`** lets the application keep writing while the index is built. A plain `CREATE INDEX` blocks every `INSERT`, `UPDATE` and `DELETE` on the table until it finishes.
- **Composite index** `(customer_id, created_at DESC)`: the filter column first, then the sort column. PostgreSQL finds the customer and reads the entries already in the right order, so no sort is needed. A query that filters only by `customer_id` can use it too; a query that filters only by `created_at` cannot.
- **Partial index** `(created_at) WHERE status = 'pending'`: only the rows that one kind of query needs. It is smaller (here about a quarter of a full index) and cheaper to keep up to date.
- **Index-only scan:** when the index contains every column the query needs, and the visibility map says the pages are all-visible, PostgreSQL does not read the table at all (`Heap Fetches: 0`).
- **An index is not free:** it uses disk space, and every `INSERT`, `UPDATE` and `DELETE` must update it too. Add the indexes that real queries need, not one for every column.
- **Measure again in the same way:** same queries, same values, same number of calls, a new label (`after_index`). Then compare p95 before and after.

**Pitfalls**

- ⚠️ `CREATE INDEX CONCURRENTLY` cannot run inside a transaction block. In pgAdmin, run it on its own.
- ⚠️ If a `CONCURRENTLY` build fails (for example, it is cancelled), it leaves an **invalid** index behind. It is not used for reads, but it is still updated on every write. Check `pg_index.indisvalid`, then drop it with `DROP INDEX CONCURRENTLY` and create it again.
- ⚠️ A partial index is used only when the query's `WHERE` clause includes its condition. `WHERE status = 'paid'` cannot use an index built `WHERE status = 'pending'`.
- ⚠️ A Seq Scan after adding an index is not always a mistake. A report that needs most rows of a table is cheaper as one sequential read than as a million jumps through an index.

<details>
<summary>Check yourself</summary>

1. Why is `order_items.order_id` the first index to create in this project?
   → `pg_stat_statements` shows that the two most expensive queries, C and B, both read `order_items` completely to find the items of one order. One index fixes that part of both.
2. A query filters by `created_at` only. Can it use the index `(customer_id, created_at DESC)`?
   → Not efficiently. The index is sorted by `customer_id` first; `created_at` is only in order within each customer.
3. The report "10 customers with the highest revenue" still uses a Seq Scan after the indexes. Is that a problem?
   → No. It needs `total_amount` of every order, so reading the whole table in order is the cheapest way.

</details>

---

## 7. A live incident: a session that blocks the others

**File:** [`sql/11_blocking_incident.sql`](../sql/11_blocking_incident.sql)

**Key points**

- **A row lock lasts until the transaction ends.** An `UPDATE` locks the rows it changes. The lock is released only at `COMMIT` or `ROLLBACK`, not when the `UPDATE` finishes.
- **The classic blocker does nothing.** Its state in `pg_stat_activity` is `idle in transaction`: a transaction is open, but no statement runs. It uses no CPU, so it does not look busy, yet everyone who needs its rows waits.
- **Three views, three questions:**
  - `pg_stat_activity`: what is every session doing? (`state`, `wait_event_type`, transaction age)
  - `pg_blocking_pids(pid)`: who blocks this session?
  - `pg_locks`: which locks are held (`granted = true`) and which are awaited (`granted = false`)?
- **A waiting `UPDATE` waits for a transaction, not for a row.** In `pg_locks` it appears as `locktype = transactionid`, `mode = ShareLock`, `granted = false`, on the transaction id of the blocker.
- **Resolve in order:**
  1. find the owner of the blocking session and ask them to `COMMIT` or `ROLLBACK`,
  2. only if that is not possible: `pg_terminate_backend(pid)`. It closes the connection and rolls back its unfinished work.
- **`lock_timeout`** makes a statement give up after waiting for a lock too long, instead of waiting forever. The application gets an error it can handle.

**Pitfalls**

- ⚠️ The `query` column of an idle session shows its **last** statement, which already finished. It is a clue about what the transaction did, not what it is doing.
- ⚠️ `pg_cancel_backend` does not help against an `idle in transaction` blocker: it stops only a statement that is running. The blocker runs nothing.
- ⚠️ Before `pg_terminate_backend`, check the pid twice. Ending the wrong session, or a session that is in the middle of important work, makes the incident worse.
- ⚠️ Blocking is not a deadlock. In blocking, one session waits for another that could finish at any time. In a deadlock, two sessions wait for each other, so neither can ever finish; PostgreSQL notices this after `deadlock_timeout` (1 second by default) and cancels one of them with an error.

<details>
<summary>Check yourself</summary>

1. `pg_stat_activity` shows a session in `idle in transaction` for 40 minutes. Why is that a problem, if it does nothing?
   → Its open transaction still holds the locks of everything it changed. Every session that needs those rows waits. It also keeps old row versions from being cleaned up by `VACUUM`.
2. Which function answers "who blocks session 104?"
   → `pg_blocking_pids(104)`.
3. Why is `ROLLBACK` by the owner better than `pg_terminate_backend`?
   → The owner knows whether the work should be committed or thrown away. Terminating always throws it away and closes the connection, which the application may not expect.
4. What is the difference between blocking and a deadlock?
   → Blocking: one waits for the other, and it ends when the other finishes. Deadlock: both wait for each other; it never ends by itself, so PostgreSQL cancels one.

</details>

---

## 8. Preventing it: time limits per role

**File:** [`sql/12_role_timeouts.sql`](../sql/12_role_timeouts.sql)

**Key points**

- **Three limits, three different questions:**
  - `lock_timeout`: how long may one statement **wait for a lock**?
  - `statement_timeout`: how long may one statement **run** in total?
  - `idle_in_transaction_session_timeout`: how long may a session **sit idle with an open transaction**? Then the session is ended and its transaction rolled back, which releases its locks.
- **`ALTER ROLE ... IN DATABASE ... SET`** stores a default for one role in one database. Every new login of that role gets it, without a change in the application. Other databases are not affected.
- **Different roles, different limits.** The application (`app_user`) runs short statements and must never hang, so its limits are seconds. Reports (`report_user`) may run longer, so their `statement_timeout` is larger.
- **`lock_timeout` shorter than `statement_timeout`**, so a lock wait fails with its own, clearer error: *lock timeout*, not *statement timeout*.
- **Check where a value comes from:** `pg_settings.source = 'database user'` means it came from `ALTER ROLE ... IN DATABASE`. The stored settings are in `pg_db_role_setting`.

**Pitfalls**

- ⚠️ The settings are read **at login**. Connections that were already open keep their old values, and `SET ROLE app_user` does not load them either. Test with a new connection.
- ⚠️ Check **who** you are before a test: `SELECT current_user;`. In this lab, after a lost connection pgAdmin reconnected tab 2 as `postgres`, which has none of the limits, and the idle test silently did nothing. The `pg_stat_activity` watch query (filtered on `usename = 'app_user'`) returned no rows and showed the mistake.
- ⚠️ When PostgreSQL ends a session, the client may show only a general "connection lost" message. The exact reason (`terminating connection due to idle-in-transaction timeout`) is in the **server log**.
- ⚠️ These are defaults, not security controls: a session can change them with `SET statement_timeout = 0`. They protect against mistakes, not against someone who wants to get around them.
- ⚠️ Do not set `statement_timeout` on the whole server (`ALTER SYSTEM`) without thinking: maintenance work such as `VACUUM`, `CREATE INDEX` or a backup run by a role with that limit would be cancelled too.
- ⚠️ Too short a limit turns slow moments into errors. Choose values from the measured latency (here p95 is well under 5 ms after the fix, so 5 s leaves a lot of room) and make the application retry or report the error.

<details>
<summary>Check yourself</summary>

1. A session ran `BEGIN; UPDATE ...` and then nothing for 10 minutes. Which setting ends it, and what happens to its change?
   → `idle_in_transaction_session_timeout`. The session is ended and its transaction is rolled back, so the change is lost and the lock is released.
2. Why does `lock_timeout` not stop a slow query that waits for no lock, for example a big report?
   → It limits only the time spent **waiting for a lock**. A statement that runs too long is limited by `statement_timeout`.
3. You ran `ALTER ROLE app_user IN DATABASE shop_perf SET lock_timeout = '3s'` and then checked with `SHOW lock_timeout` in your open `app_user` connection. It shows 0. Why?
   → The setting is read at login. Open a new connection.

</details>
