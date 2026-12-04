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

[`sql/06_explain_baseline.sql`](../sql/06_explain_baseline.sql), second run of each query. Screenshots: [`03_explain_orders_by_customer.png`](03_explain_orders_by_customer.png), [`03_explain_items_by_order.png`](03_explain_items_by_order.png), [`03_explain_join_1.png`](03_explain_join_1.png), [`03_explain_join_2.png`](03_explain_join_2.png)

| Query | Returns | Plan | Rows read and thrown away | Execution time |
| ----- | ------- | ---- | ------------------------- | -------------- |
| A: 10 latest orders of a customer | 10 rows | Parallel Seq Scan on `orders` (3 processes) | 333,317 per process × 3 ≈ 1,000,000 | 34.8 ms |
| B: items of an order | 3 rows | Parallel Seq Scan on `order_items` | all 2,500,000 rows except 3 | 76.1 ms |
| C: a customer's orders with item counts | 50 rows | Parallel Hash Join over **two** seq scans | both tables, completely | 186.9 ms |

**Query B in pages:** `shared hit=4,472` + `shared read=16,362` = **20,834 pages ≈ 163 MB**, exactly the size of `order_items`. To return 3 rows, the whole table was read.

### What the plans say

- All three queries read **every page** of the tables they touch, because the columns they filter or join on (`customer_id`, `order_id`) have no index.
- The work grows with the **table**, not with the result: query B returns 3 rows and reads 163 MB.
- The times look acceptable for one call. Section 3 measures many calls.

## 3. Latency before the fix

[`sql/08_measure_latency.sql`](../sql/08_measure_latency.sql), run label `before_index`: 200 calls per query, each with a different customer or order. The `CALL` took 45.5 s in pgAdmin. Screenshot: [`04_latency_before.png`](04_latency_before.png)

| Query | Calls | avg (ms) | p50 (ms) | p95 (ms) | p99 (ms) | max (ms) | Rows returned |
| ----- | ----- | -------- | -------- | -------- | -------- | -------- | ------------- |
| A: 10 latest orders of a customer | 200 | 41.15 | 40.12 | 48.68 | 60.94 | 70.16 | 2,000 (10 per call) |
| B: items of an order | 200 | 73.47 | 72.73 | 83.80 | 99.06 | 115.92 | 500 (2.5 per call on average) |
| C: a customer's orders with item counts | 200 | 112.06 | 111.00 | 125.23 | 149.40 | 151.85 | 10,000 (50 per call) |

### What the numbers say

- **p50 and p95 are close:** p95 is only 13–21% above p50 (query B: (83.80 − 72.73) / 72.73 ≈ 15%). Almost every call takes about the same time, because every call reads the whole table. The problem is the work **every** call does, not a few unlucky calls.
- **Average ≈ p50:** with such an even distribution, the average hides nothing here. It would hide a tail if the durations were uneven (lesson 1).
- **The small tail** (p99, max) comes from the environment, not from the queries: other work on the machine, Docker Desktop, background processes such as the checkpointer. All calls do the same work, so the extra time is waiting, not reading.
- The rows returned match the expected values, so every call did the work it was meant to do.
