# Learning Notes

🇬🇧 **English** | 🇹🇷 [Türkçe](LEARNING_NOTES.tr.md)

These notes turn this project into a course. Each lesson lists the topics to learn, the pitfalls that are easy to miss, and a few questions to check yourself. New lessons are added as the project moves forward.

**How to study:** read the key points, run the linked SQL in a throwaway database, answer the check questions **before** you open the answers, and come back a week later to answer them again.

## Contents

1. [Performance basics: what "slow" means](#1-performance-basics-what-slow-means)
2. [Test data at a realistic size](#2-test-data-at-a-realistic-size)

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
