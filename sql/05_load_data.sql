-- =====================================================================
-- 05_load_data.sql
-- Purpose: Load a data set large enough to make slow queries visible:
--          20,000 customers, 1,000,000 orders and 2,500,000 order items
--          (about 316 MB).
-- Run in:  shop_perf database, as the postgres user.
-- Usage:   Run sections 1 to 5 together (F5). It takes about a minute.
--          Then run the VACUUM statement at the end on its own.
-- Turkish version with learning notes: sql/tr/05_load_data.sql
--
-- The data is deterministic: there is no random() and no now().
-- Every run produces exactly the same rows, so anyone who rebuilds
-- the project gets the same counts and the same query results.
-- =====================================================================


-- 1) 20,000 customers
--    example.com is a domain reserved for examples.
INSERT INTO app.customers (full_name, email, city, created_at)
SELECT 'Test Customer ' || g,
       'customer' || g || '@example.com',
       (ARRAY['Istanbul', 'Ankara', 'Izmir', 'Bursa', 'Antalya'])[1 + g % 5],
       timestamptz '2025-01-01 00:00:00+00' + g * interval '1 minute'
FROM generate_series(1, 20000) AS g;


-- 2) 1,000,000 orders: 50 per customer, one per minute from 2025-01-01
--    The total of each order is calculated here from the same formula
--    that creates its items in section 3. In project 2, an UPDATE did
--    this afterwards; on 1,000,000 rows that UPDATE would leave
--    1,000,000 dead tuples behind.
--    This works because the table is new and empty: order ids start
--    at 1, so the order id is the same as g.
INSERT INTO app.orders (customer_id, status, total_amount, created_at)
SELECT 1 + g % 20000,
       (ARRAY['pending', 'paid', 'shipped', 'cancelled'])[1 + g % 4],
       t.total,
       timestamptz '2025-01-01 00:00:00+00' + g * interval '1 minute'
FROM generate_series(1, 1000000) AS g
CROSS JOIN LATERAL (
    SELECT sum((1 + (g + i) % 3) * (ARRAY[450, 250, 3200, 900, 1100])[1 + (g + i) % 5]) AS total
    FROM generate_series(1, 1 + g % 4) AS i
) AS t;


-- 3) 1 to 4 items per order: 2,500,000 items in total
--    (order id % 4) is 0, 1, 2 or 3 equally often, so the average is 2.5.
INSERT INTO app.order_items (order_id, product_name, quantity, unit_price)
SELECT o.id,
       (ARRAY['Keyboard', 'Mouse', 'Monitor', 'Headset', 'Webcam'])[1 + (o.id + i) % 5],
       1 + (o.id + i) % 3,
       (ARRAY[450, 250, 3200, 900, 1100])[1 + (o.id + i) % 5]
FROM app.orders AS o
CROSS JOIN generate_series(1, 1 + o.id % 4) AS i;


-- 4) Check the row counts
SELECT (SELECT count(*) FROM app.customers)   AS customers,
       (SELECT count(*) FROM app.orders)      AS orders,
       (SELECT count(*) FROM app.order_items) AS order_items;
-- Expected: 20000 | 1000000 | 2500000


-- 5) Check that every order total matches the sum of its items
SELECT count(*) AS wrong_totals
FROM app.orders AS o
JOIN (SELECT order_id, sum(quantity * unit_price) AS items_total
      FROM app.order_items
      GROUP BY order_id) AS s ON s.order_id = o.id
WHERE s.items_total <> o.total_amount;
-- Expected: 0


-- 6) Refresh the planner statistics and build the visibility map
--    (a later step uses it for index-only scans).
--    Run this statement ON ITS OWN: VACUUM cannot run inside a
--    transaction block, and pgAdmin sends a multi-statement selection
--    as one transaction.
VACUUM (ANALYZE) app.customers, app.orders, app.order_items;
