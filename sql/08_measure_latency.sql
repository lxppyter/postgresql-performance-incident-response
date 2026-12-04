-- =====================================================================
-- 08_measure_latency.sql
-- Purpose: Measure the four queries 200 times each and report the
--          latency distribution: average, p50, p95, p99 and maximum.
-- Run in:  shop_perf database, as the postgres user.
-- Usage:   Run every section ON ITS OWN.
--          Section 1: before the fix. About a minute (800 calls).
--          Section 2: after 10_create_indexes.sql. About a second.
--          Section 3: the report. Section 4: before and after side by side.
-- Turkish version with learning notes: sql/tr/08_measure_latency.sql
--
-- Percentiles: sort all durations from fastest to slowest.
--   p50 (median) = the value in the middle: a typical call
--   p95          = 95% of the calls are at or below this value
--   p99          = 99% of the calls are at or below this value
--   max          = the single slowest call (p100)
-- percentile_disc returns a value that really occurred in the list,
-- which matches the "position in the sorted list" idea.
--
-- These are server-side times, measured inside PostgreSQL. The network
-- and the application add their own time on top.
-- =====================================================================


-- 1) Measure. Use a new label for every new measurement; running the
--    same label again replaces its old samples.
CALL perf.measure_latency('before_index', 200);


-- 2) Measure again after the fix (10_create_indexes.sql), with a new label.
--    Same queries, same values, same number of calls: only the indexes differ.
CALL perf.measure_latency('after_index', 200);


-- 3) Report
SELECT run_label,
       query_name,
       count(*)                                                          AS calls,
       round(avg(duration_ms), 2)                                        AS avg_ms,
       round(percentile_disc(0.50) WITHIN GROUP (ORDER BY duration_ms), 2) AS p50_ms,
       round(percentile_disc(0.95) WITHIN GROUP (ORDER BY duration_ms), 2) AS p95_ms,
       round(percentile_disc(0.99) WITHIN GROUP (ORDER BY duration_ms), 2) AS p99_ms,
       round(max(duration_ms), 2)                                        AS max_ms,
       sum(rows_returned)                                                AS rows_returned
FROM perf.latency_samples
GROUP BY run_label, query_name
ORDER BY run_label, query_name;
-- Expected rows_returned per 200 calls: A 2000, B 500, C 10000, D 4000


-- 4) Before and after side by side
--    times_faster = p95 before / p95 after: how many times faster the
--    slow tail became.
WITH s AS (
    SELECT run_label,
           query_name,
           percentile_disc(0.50) WITHIN GROUP (ORDER BY duration_ms) AS p50,
           percentile_disc(0.95) WITHIN GROUP (ORDER BY duration_ms) AS p95
    FROM perf.latency_samples
    WHERE run_label IN ('before_index', 'after_index')
    GROUP BY run_label, query_name
)
SELECT b.query_name,
       round(b.p50, 2)          AS p50_before_ms,
       round(a.p50, 2)          AS p50_after_ms,
       round(b.p95, 2)          AS p95_before_ms,
       round(a.p95, 2)          AS p95_after_ms,
       round(b.p95 / a.p95, 0)  AS p95_times_faster
FROM s AS b
JOIN s AS a ON a.query_name = b.query_name
WHERE b.run_label = 'before_index'
  AND a.run_label = 'after_index'
ORDER BY b.query_name;
-- Expected: 4 rows. Every query is many times faster; C the least,
-- because it still reads 50 orders and their items.
