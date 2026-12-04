-- =====================================================================
-- 08_measure_latency.sql
-- Purpose: Measure the four queries 200 times each and report the
--          latency distribution: average, p50, p95, p99 and maximum.
-- Run in:  shop_perf database, as the postgres user.
-- Usage:   Section 1: run the CALL on its own. It takes about a
--          minute before the index fix (800 calls).
--          Section 2: run the report on its own.
--          The same file is used again after the fix, with another label.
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


-- 2) Report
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
