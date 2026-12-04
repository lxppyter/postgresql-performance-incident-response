-- =====================================================================
-- 07_latency_setup.sql
-- Purpose: Create a small measuring tool: a table that stores the
--          duration of every call, and a procedure that calls the four
--          queries from 06_explain_baseline.sql many times with
--          different values.
-- Run in:  shop_perf database, as the postgres user.
-- Usage:   Run the whole file once (F5). It only creates objects;
--          the measurement itself is started in 08_measure_latency.sql.
--          If the schema and the table already exist (for example, from
--          a version of this file without query D), run only section 3:
--          it replaces the procedure.
-- Turkish version with learning notes: sql/tr/07_latency_setup.sql
--
-- One EXPLAIN ANALYZE shows ONE call. Users feel the distribution of
-- many calls: most are fast, some are slow. Percentiles (p50, p95, p99)
-- describe that distribution.
-- =====================================================================


-- 1) A separate schema for the measuring tools.
--    It belongs to postgres and no application role gets access to it:
--    it is a DBA tool, not part of the application.
CREATE SCHEMA perf;


-- 2) One row per measured call
CREATE TABLE perf.latency_samples (
    id             bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_label      text        NOT NULL,   -- e.g. 'before_index', 'after_index'
    query_name     text        NOT NULL,   -- A, B, C or D, as in 06_explain_baseline.sql
    call_no        integer     NOT NULL,
    param          bigint      NOT NULL,   -- the customer_id or order_id that was used;
                                           -- for D, minutes after 2025-01-01
    rows_returned  bigint      NOT NULL,
    duration_ms    numeric     NOT NULL,
    measured_at    timestamptz NOT NULL DEFAULT clock_timestamp()
);


-- 3) The procedure that makes the calls
--    clock_timestamp() returns the real time at the moment it is called.
--    now() would not work: it returns the start time of the transaction,
--    which is the same for every call in this procedure (as seen in project 2).
--
--    The values are deterministic but spread over the whole table:
--    (n * 7919) % 20000 jumps around instead of counting 1, 2, 3, ...
--    so every call looks for a different customer or order.
--
--    EXECUTE ... USING sends the value as a parameter, as an
--    application would. GET DIAGNOSTICS reads how many rows came back.
--
--    Running the same label again replaces its old samples, so a
--    repeated measurement never mixes with an earlier one.
CREATE OR REPLACE PROCEDURE perf.measure_latency(p_label text, p_calls integer DEFAULT 200)
LANGUAGE plpgsql
AS $$
DECLARE
    n          integer;
    v_param    bigint;
    v_rows     bigint;
    v_started  timestamptz;
BEGIN
    DELETE FROM perf.latency_samples WHERE run_label = p_label;

    FOR n IN 1 .. p_calls LOOP

        -- Query A: the 10 latest orders of one customer
        v_param   := 1 + (n * 7919) % 20000;
        v_started := clock_timestamp();
        EXECUTE 'SELECT id, status, total_amount, created_at
                 FROM app.orders
                 WHERE customer_id = $1
                 ORDER BY created_at DESC
                 LIMIT 10'
        USING v_param;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        INSERT INTO perf.latency_samples (run_label, query_name, call_no, param, rows_returned, duration_ms)
        VALUES (p_label, 'A', n, v_param, v_rows,
                extract(epoch FROM clock_timestamp() - v_started) * 1000);

        -- Query B: the items of one order
        v_param   := 1 + (n * 104729) % 1000000;
        v_started := clock_timestamp();
        EXECUTE 'SELECT product_name, quantity, unit_price
                 FROM app.order_items
                 WHERE order_id = $1'
        USING v_param;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        INSERT INTO perf.latency_samples (run_label, query_name, call_no, param, rows_returned, duration_ms)
        VALUES (p_label, 'B', n, v_param, v_rows,
                extract(epoch FROM clock_timestamp() - v_started) * 1000);

        -- Query C: one customer's orders with their item count and total
        v_param   := 1 + (n * 7919) % 20000;
        v_started := clock_timestamp();
        EXECUTE 'SELECT o.id, o.created_at, count(*), sum(i.quantity * i.unit_price)
                 FROM app.orders AS o
                 JOIN app.order_items AS i ON i.order_id = o.id
                 WHERE o.customer_id = $1
                 GROUP BY o.id, o.created_at
                 ORDER BY o.created_at DESC'
        USING v_param;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        INSERT INTO perf.latency_samples (run_label, query_name, call_no, param, rows_returned, duration_ms)
        VALUES (p_label, 'C', n, v_param, v_rows,
                extract(epoch FROM clock_timestamp() - v_started) * 1000);

        -- Query D: the 20 latest pending orders before a point in time.
        --          The point moves between about a week and 23 months
        --          after 2025-01-01, so there are always enough rows.
        v_param   := 10000 + (n * 7919) % 990000;
        v_started := clock_timestamp();
        EXECUTE 'SELECT id, customer_id, total_amount, created_at
                 FROM app.orders
                 WHERE status = ''pending''
                   AND created_at < $1
                 ORDER BY created_at DESC
                 LIMIT 20'
        USING timestamptz '2025-01-01 00:00:00+00' + v_param * interval '1 minute';
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        INSERT INTO perf.latency_samples (run_label, query_name, call_no, param, rows_returned, duration_ms)
        VALUES (p_label, 'D', n, v_param, v_rows,
                extract(epoch FROM clock_timestamp() - v_started) * 1000);

    END LOOP;
END;
$$;
