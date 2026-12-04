# Performance Results

🇬🇧 **English** | 🇹🇷 [Türkçe](performance-results.tr.md)

Measurements of the performance work. Each section is filled in as the matching step is done.

## 1. Test data

Loaded with [`sql/05_load_data.sql`](../sql/05_load_data.sql). Screenshots: [`01_setup.png`](01_setup.png), [`02_row_counts.png`](02_row_counts.png)

| Item | Value |
| ---- | ----- |
| customers / orders / order_items | 20,000 / 1,000,000 / 2,500,000 rows |
| Orders whose total does not match their items | 0 |
| Load time (sections 1–5 in pgAdmin) | 38.4 s |
| Table size in 8 kB pages | `orders` 8,475 (66 MB), `order_items` 20,834 (163 MB) |
| Indexes in the `app` schema | 4, all from `PRIMARY KEY` and `UNIQUE` constraints; none on `orders.customer_id` or `order_items.order_id` |

pgAdmin lists the indexes behind constraints under *Constraints*, so the *Indexes* node of `orders` is empty. `pg_indexes` shows all of them.

## 2. Query plans before the fix

[`sql/06_explain_baseline.sql`](../sql/06_explain_baseline.sql), second run of each query. Screenshots: [`03_explain_orders_by_customer.png`](03_explain_orders_by_customer.png), [`03_explain_items_by_order.png`](03_explain_items_by_order.png), [`03_explain_join_1.png`](03_explain_join_1.png), [`03_explain_join_2.png`](03_explain_join_2.png), [`03_explain_pending_orders.png`](03_explain_pending_orders.png)

| Query | Returns | Plan | Rows read and thrown away | Execution time |
| ----- | ------- | ---- | ------------------------- | -------------- |
| A: 10 latest orders of a customer | 10 rows | Parallel Seq Scan on `orders` (3 processes) | 333,317 per process × 3 ≈ 1,000,000 | 34.8 ms |
| B: items of an order | 3 rows | Parallel Seq Scan on `order_items` | all 2,500,000 rows except 3 | 76.1 ms |
| C: a customer's orders with item counts | 50 rows | Parallel Hash Join over **two** seq scans | both tables, completely | 186.9 ms |
| D: 20 latest pending orders before a date | 20 rows | Parallel Seq Scan on `orders`, then a top-N heapsort | about 814,000 (every order that is not pending or is too new) | 71.1 ms |

**Query B in pages:** `shared hit=4,472` + `shared read=16,362` = **20,834 pages ≈ 163 MB**, exactly the size of `order_items`. To return 3 rows, the whole table was read.

**Query D in pages:** `shared hit=6,609` + `shared read=1,942` = 8,551 pages. The scan node itself reads 8,475 pages, the size of `orders`; the rest are small system pages read by the parallel worker processes. `top-N heapsort` keeps only the best 20 rows in 27 kB of memory, but to find them, every order is looked at.

### What the plans say

- All four queries read **every page** of the tables they touch, because the columns they filter or join on (`customer_id`, `order_id`, `status` with `created_at`) have no index.
- The work grows with the **table**, not with the result: query B returns 3 rows and reads 163 MB.
- The times look acceptable for one call. Section 3 measures many calls.

## 3. Latency before the fix

[`sql/08_measure_latency.sql`](../sql/08_measure_latency.sql), run label `before_index`: 200 calls per query, each with a different customer, order or date. `pg_stat_statements` was on during this run (section 4). Screenshot: [`04_latency_before.png`](04_latency_before.png)

| Query | Calls | avg (ms) | p50 (ms) | p95 (ms) | p99 (ms) | max (ms) | Rows returned |
| ----- | ----- | -------- | -------- | -------- | -------- | -------- | ------------- |
| A: 10 latest orders of a customer | 200 | 27.13 | 26.78 | 31.73 | 36.42 | 46.23 | 2,000 (10 per call) |
| B: items of an order | 200 | 63.41 | 62.72 | 70.51 | 87.52 | 128.30 | 500 (2.5 per call on average) |
| C: a customer's orders with item counts | 200 | 102.95 | 102.78 | 115.15 | 129.03 | 142.29 | 10,000 (50 per call) |
| D: 20 latest pending orders before a date | 200 | 45.16 | 43.46 | 61.80 | 65.27 | 68.35 | 4,000 (20 per call) |

### What the numbers say

- **p50 and p95 are close for A, B and C:** p95 is only 12–19% above p50 (query B: (70.51 − 62.72) / 62.72 ≈ 12%). Almost every call takes about the same time, because every call reads the whole table. The problem is the work **every** call does, not a few unlucky calls.
- **Query D has a wider spread** (p95 is 42% above p50). Every call reads the whole table too, but the date changes from call to call, so the number of orders that pass the filter and go into the sort changes as well. This is probably why some calls do a little more work.
- **The small tail** (p99, max) of A, B and C comes from the environment, not from the queries: other work on the machine, Docker Desktop, background processes such as the checkpointer.
- The rows returned match the expected values, so every call did the work it was meant to do.
- **Runs on the same machine differ.** A first run with A, B and C only (before query D was added) was 9–52% slower than this one, for the same work. This run replaced it. The measurement after the fix is made right after this one, under the same conditions.

## 4. Finding the cause with pg_stat_statements

[`sql/09_pg_stat_statements.sql`](../sql/09_pg_stat_statements.sql), after a counter reset and the measurement in section 3. Screenshot: [`05_pg_stat_statements.png`](05_pg_stat_statements.png)

Statements that ran inside the measuring procedure (`toplevel = false`), sorted by total time:

| Rank | Query | Calls | Pages per call | Which table is read completely |
| ---- | ----- | ----- | -------------- | ------------------------------ |
| 1 | C: a customer's orders with item counts | 200 | 29,325 | both: `orders` 8,475 + `order_items` 20,834 |
| 2 | B: items of an order | 200 | 20,834 | `order_items` |
| 3 | D: 20 latest pending orders before a date | 200 | 8,551 | `orders` |
| 4 | A: 10 latest orders of a customer | 200 | 8,475 | `orders` |

The `CALL` of the procedure is listed above them with the time of everything inside it, so it is not added to these rows. The `INSERT` and `DELETE` of the measuring tool cost almost nothing.

### What the list says

- Without opening a single plan, the list shows that **every call** of every application query reads at least one whole table: the pages per call match the table sizes.
- The two most expensive queries, C and B, share one cause: **`order_items.order_id` has no index.** One index fixes the biggest part of both. That is the first fix.

## 5. After the fix: three indexes

[`sql/10_create_indexes.sql`](../sql/10_create_indexes.sql): three indexes created with `CREATE INDEX CONCURRENTLY`, then `ANALYZE`. Screenshot: [`06_indexes.png`](06_indexes.png)

| Index | For | Size |
| ----- | --- | ---- |
| `idx_order_items_order_id` on `order_items (order_id)` | B and C | 38 MB |
| `idx_orders_customer_created` on `orders (customer_id, created_at DESC)` | A and C | 30 MB |
| `idx_orders_pending_created` on `orders (created_at) WHERE status = 'pending'` | D | 5,512 kB |

All indexes are valid (`indisvalid = true`). The partial index is about a fifth of the composite one: it holds only the pending orders, a quarter of all rows, and one column instead of two.

### Query B, before and after

[`sql/06_explain_baseline.sql`](../sql/06_explain_baseline.sql), section 3, second run. Screenshots: [`07_explain_after_items_by_order.png`](07_explain_after_items_by_order.png), [`07_explain_after_join.png`](07_explain_after_join.png)

| | Before | After |
| - | ------ | ----- |
| Plan | Parallel Seq Scan on `order_items` | Index Scan using `idx_order_items_order_id` |
| Pages read | 20,834 | 4 |
| Execution time | 76.1 ms | 0.040 ms |

### Latency before and after

[`sql/08_measure_latency.sql`](../sql/08_measure_latency.sql), run label `after_index`, the same 200 parameters per query as `before_index`. The whole run took about a second instead of about a minute. Screenshot: [`08_latency_after.png`](08_latency_after.png)

| Query | p50 before (ms) | p50 after (ms) | p95 before (ms) | p95 after (ms) | p95 times faster |
| ----- | --------------- | -------------- | --------------- | -------------- | ---------------- |
| A: 10 latest orders of a customer | 26.78 | 0.11 | 31.73 | 0.22 | 148 |
| B: items of an order | 62.72 | 0.05 | 70.51 | 0.16 | 430 |
| C: a customer's orders with item counts | 102.78 | 1.78 | 115.15 | 3.76 | 31 |
| D: 20 latest pending orders before a date | 43.46 | 0.14 | 61.80 | 0.33 | 186 |

The speed-up is computed from the unrounded values, so it can differ slightly from dividing the rounded ones.

### pg_stat_statements after the fix

[`sql/09_pg_stat_statements.sql`](../sql/09_pg_stat_statements.sql), after a counter reset and the `after_index` run. Screenshot: [`09_pg_stat_statements_after.png`](09_pg_stat_statements_after.png)

| Query | Pages per call before | Pages per call after |
| ----- | --------------------- | -------------------- |
| C: a customer's orders with item counts | 29,325 | 253 |
| A: 10 latest orders of a customer | 8,475 | 13 |
| D: 20 latest pending orders before a date | 8,551 | 5 |
| B: items of an order | 20,834 | 4 |

### Two other effects of an index

[`sql/10_create_indexes.sql`](../sql/10_create_indexes.sql), sections 6 and 7.

| Query | Plan | Pages read | Execution time |
| ----- | ---- | ---------- | -------------- |
| How many orders does customer 4242 have? | Index Only Scan using `idx_orders_customer_created`, `Heap Fetches: 0` | 4 | 0.049 ms |
| 10 customers with the highest revenue | Parallel Seq Scan on `orders`, even though `customer_id` now has an index | 5,770 + 2,705 = 8,475 | 204.1 ms |

- **Index-only scan:** everything the count needs (`customer_id`) is in the index, and `VACUUM` marked the table pages as visible to everyone. So PostgreSQL never reads the table (the *heap*): `Heap Fetches: 0`.
- **The report keeps its Seq Scan, and that is correct:** it needs `total_amount` of every order, which is not in any index. Reading the whole table once (8,475 pages, the size of `orders`) is cheaper than jumping through an index a million times.

### What the results say

- The work now grows with the **result**, not with the table: query B reads 4 pages for 3 rows instead of the whole 163 MB table.
- **C improved the least (31×).** It still needs 50 orders and their roughly 125 items, which sit on different pages, so it reads about 250 pages per call. B needs one order's items, a few pages.
- After the fix every query takes well under 5 ms at p95. At this level, small effects of the environment are a large part of each number, so the exact speed-ups matter less than their size.
- The indexes are not free: 30 MB + 5.4 MB on `orders` and 38 MB on `order_items`, about 73 MB in all, and every `INSERT`, `UPDATE` and `DELETE` must now update them too.
