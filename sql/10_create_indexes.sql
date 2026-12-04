-- =====================================================================
-- 10_create_indexes.sql
-- Purpose: Fix the four slow queries with three indexes, without
--          stopping the application, and look at two cases where an
--          index changes something unexpected.
-- Run in:  shop_perf database, as the postgres user.
-- Usage:   Run every section ON ITS OWN (select it, then F5).
--          After this file, run sections 2 to 5 of
--          06_explain_baseline.sql again to see the new plans.
-- Turkish version with learning notes: sql/tr/10_create_indexes.sql
--
-- Why CONCURRENTLY?
--   A plain CREATE INDEX blocks every INSERT, UPDATE and DELETE on the
--   table until the index is finished. On a live system, the
--   application waits.
--   CREATE INDEX CONCURRENTLY lets writes continue. In exchange, it is
--   slower (it reads the table twice), it cannot run inside a
--   transaction block, and if it fails, it leaves an INVALID index
--   behind that must be dropped (DROP INDEX CONCURRENTLY) and created
--   again. Section 4 checks for that.
--
-- The indexes belong to the table owner (shop_owner) automatically.
-- =====================================================================


-- 1) The first fix: the foreign key column order_items.order_id
--    pg_stat_statements put the two most expensive queries on top,
--    C and B. Both read the whole order_items table to find the items
--    of one order. This one index fixes that part of both.
CREATE INDEX CONCURRENTLY idx_order_items_order_id
    ON app.order_items (order_id);


-- 2) Query A: the 10 latest orders of one customer
--    A composite index: first customer_id (the filter), then
--    created_at DESC (the sort). PostgreSQL finds the customer and reads
--    the first 10 entries in the right order: no sort is needed.
--    Query C uses its first column, customer_id, too.
CREATE INDEX CONCURRENTLY idx_orders_customer_created
    ON app.orders (customer_id, created_at DESC);


-- 3) Query D: the latest pending orders before a date
--    A PARTIAL index: it contains only the rows WHERE status = 'pending',
--    a quarter of the table, so it is about a quarter of the size.
--    It is used only by queries whose WHERE clause includes
--    status = 'pending'.
CREATE INDEX CONCURRENTLY idx_orders_pending_created
    ON app.orders (created_at)
    WHERE status = 'pending';


-- 4) Are all indexes valid, and how big are they?
--    indisvalid = false means a CONCURRENTLY build failed: drop the
--    index and create it again.
--    An index makes reads faster, but it uses disk space and every
--    INSERT, UPDATE and DELETE must update it too.
SELECT c.relname                                AS index_name,
       t.relname                                AS table_name,
       i.indisvalid                             AS is_valid,
       pg_relation_size(c.oid) / 8192           AS pages,
       pg_size_pretty(pg_relation_size(c.oid))  AS size
FROM pg_index AS i
JOIN pg_class AS c ON c.oid = i.indexrelid
JOIN pg_class AS t ON t.oid = i.indrelid
JOIN pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'app'
ORDER BY t.relname, c.relname;
-- Expected: 7 rows, all is_valid = true. The three new ones:
--   idx_order_items_order_id      about 38 MB
--   idx_orders_customer_created   about 30 MB
--   idx_orders_pending_created    about 5.4 MB (partial: a quarter of the rows)


-- 5) Refresh the planner statistics
ANALYZE app.orders, app.order_items;


-- 6) An index-only scan: how many orders does customer 4242 have?
--    Everything the query needs (customer_id) is in the index, and
--    VACUUM marked the table pages as all-visible in the visibility map
--    (05_load_data.sql). So PostgreSQL does not visit the table at all.
--    Look for: Index Only Scan, Heap Fetches: 0.
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*)
FROM app.orders
WHERE customer_id = 4242;


-- 7) An index does not help every query: the 10 customers with the
--    highest revenue.
--    customer_id has an index now, but this report needs total_amount
--    of EVERY order. Reading the whole table in order is cheaper than
--    jumping through an index one million times, so the planner keeps
--    the Seq Scan. This is the right choice, not a mistake.
EXPLAIN (ANALYZE, BUFFERS)
SELECT customer_id,
       sum(total_amount) AS revenue
FROM app.orders
GROUP BY customer_id
ORDER BY revenue DESC
LIMIT 10;
