-- =====================================================================
-- 06_explain_baseline.sql
-- Purpose: Look inside three typical application queries BEFORE any
--          fix: which indexes exist, which plan PostgreSQL chooses,
--          how many rows it throws away and how many pages it reads.
-- Run in:  shop_perf database, as the postgres user.
-- Usage:   pgAdmin shows only the result of the LAST statement.
--          Select ONE section at a time and run the selection (F5).
--          Run each EXPLAIN twice and record the second run: the first
--          run may still be loading pages into memory.
-- Turkish version with learning notes: sql/tr/06_explain_baseline.sql
--
-- EXPLAIN           shows the plan and the planner's ESTIMATES.
-- EXPLAIN ANALYZE   RUNS the query and adds the real times and rows.
-- BUFFERS           adds how many 8 kB pages were touched:
--                   shared hit  = found in PostgreSQL's memory
--                   shared read = had to be read from the operating system
--
-- WARNING: EXPLAIN ANALYZE really executes the statement. With INSERT,
-- UPDATE or DELETE it changes data. Wrap those in BEGIN ... ROLLBACK.
-- =====================================================================


-- 1) Which indexes exist?
--    pg_indexes also lists the indexes behind PRIMARY KEY and UNIQUE
--    constraints, which pgAdmin shows under "Constraints", not "Indexes".
SELECT tablename, indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'app'
ORDER BY tablename, indexname;
-- Expected: 4 rows, none of them on orders.customer_id or order_items.order_id


-- 2) Query A: "My orders" page: the 10 latest orders of one customer
--    Returns 10 rows. Look for: Seq Scan, Rows Removed by Filter, Buffers.
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, status, total_amount, created_at
FROM app.orders
WHERE customer_id = 4242
ORDER BY created_at DESC
LIMIT 10;


-- 3) Query B: "Order details" page: the items of one order
--    Returns 3 rows.
EXPLAIN (ANALYZE, BUFFERS)
SELECT product_name, quantity, unit_price
FROM app.order_items
WHERE order_id = 424242;


-- 4) Query C: one customer's orders with their item count and total
--    Returns 50 rows. Both foreign keys are missing an index here.
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.id,
       o.created_at,
       count(*)                         AS items,
       sum(i.quantity * i.unit_price)   AS items_total
FROM app.orders AS o
JOIN app.order_items AS i ON i.order_id = o.id
WHERE o.customer_id = 4242
GROUP BY o.id, o.created_at
ORDER BY o.created_at DESC;


-- 5) How big are the tables, in 8 kB pages?
--    Compare these numbers with the Buffers lines of the plans above.
SELECT relname                                AS table_name,
       relpages                               AS pages,
       pg_size_pretty(pg_relation_size(oid))  AS size
FROM pg_class
WHERE oid IN ('app.orders'::regclass, 'app.order_items'::regclass)
ORDER BY relname;
-- Expected: order_items 20834 pages (163 MB), orders 8475 pages (66 MB)
