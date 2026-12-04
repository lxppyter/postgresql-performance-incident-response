-- =====================================================================
-- 09_pg_stat_statements.sql
-- Purpose: Turn on pg_stat_statements and use it to find the queries
--          that cost the server the most time.
-- Run in:  sections 1 to 4: shop_perf database, as the postgres user.
--          Sections 5 to 8: shop_perf database, after the restart.
-- Usage:   Run every section ON ITS OWN (select it, then F5).
--          Between sections 4 and 5, restart the db container in
--          Docker Desktop. Between sections 7 and 8, run the CALL in
--          08_measure_latency.sql.
-- Turkish version with learning notes: sql/tr/09_pg_stat_statements.sql
--
-- In a real incident, nobody hands you the slow queries. This is the
-- first tool to open: pg_stat_statements keeps one row per query SHAPE
-- (values are replaced by $1, $2, ...) with the number of calls, the
-- total and mean time, the rows and the pages read.
--
-- The extension must be loaded when the server STARTS
-- (shared_preload_libraries), so it needs one restart. The setting is
-- server-wide: the databases of the other projects are not changed,
-- but their queries are counted too.
-- =====================================================================


-- 1) What is loaded at start now?
SHOW shared_preload_libraries;
-- Expected: an empty value.
-- If it is NOT empty, do not run section 2 as it is: add
-- pg_stat_statements to the existing list, separated by a comma.


-- 2) Load the extension at the next start. Run ON ITS OWN:
--    ALTER SYSTEM cannot run inside a transaction block.
--    ALTER SYSTEM writes to postgresql.auto.conf in the data volume,
--    so the setting survives restarts.
ALTER SYSTEM SET shared_preload_libraries = 'pg_stat_statements';


-- 3) Count nested statements too. Run ON ITS OWN.
--    The default, 'top', counts only the statement the client sent.
--    Our queries run INSIDE a procedure, so 'top' would show only the
--    CALL. 'all' also counts the statements inside functions and
--    procedures.
ALTER SYSTEM SET pg_stat_statements.track = 'all';


-- 4) Check what was written to postgresql.auto.conf.
--    pg_file_settings reads the configuration files as they are now;
--    "applied" says whether the running server uses the value yet.
SELECT name, setting, applied, error
FROM pg_file_settings
WHERE sourcefile LIKE '%postgresql.auto.conf'
ORDER BY name;
-- Expected: 2 rows.
--   pg_stat_statements.track  all                 applied = true
--   shared_preload_libraries  pg_stat_statements  applied = false,
--     error = "setting could not be applied": it needs a restart.


-- ---------------------------------------------------------------------
-- NOW: Docker Desktop > Containers > db > Restart.
-- Every open connection is closed. In pgAdmin, open a new Query Tool
-- on shop_perf after the container is running again.
-- ---------------------------------------------------------------------


-- 5) Check that the settings are active
SELECT name, setting
FROM pg_settings
WHERE name IN ('shared_preload_libraries', 'pg_stat_statements.track')
ORDER BY name;
-- Expected: pg_stat_statements.track = all,
--           shared_preload_libraries = pg_stat_statements


-- 6) Create the extension in this database.
--    This creates the pg_stat_statements view and its functions.
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;


-- 7) Start from zero, so that the list shows only the measurement.
SELECT pg_stat_statements_reset();


-- ---------------------------------------------------------------------
-- NOW: run section 1 of 08_measure_latency.sql (the CALL) on its own.
-- ---------------------------------------------------------------------


-- 8) Which statements cost the most time in this database?
--    total_ms       = calls x mean_ms: what the query costs the server
--    pages_per_call = 8 kB pages touched per call (shared hit + read)
--    toplevel       = true for the statement the client sent (the CALL),
--                     false for the statements that ran inside it
SELECT toplevel,
       calls,
       round(total_exec_time::numeric, 0)                                AS total_ms,
       round(mean_exec_time::numeric, 2)                                 AS mean_ms,
       round((shared_blks_hit + shared_blks_read)::numeric / calls, 0)   AS pages_per_call,
       round(rows::numeric / calls, 1)                                   AS rows_per_call,
       left(regexp_replace(query, '\s+', ' ', 'g'), 80)                  AS query
FROM pg_stat_statements
WHERE dbid = (SELECT oid FROM pg_database WHERE datname = current_database())
ORDER BY total_exec_time DESC
LIMIT 10;
-- Expected: the CALL first (it contains all the others), then the four
-- queries with 200 calls each. Their pages_per_call are close to the
-- table sizes from 06_explain_baseline.sql: every call reads the whole
-- table. The INSERT into perf.latency_samples is also listed: 800 calls,
-- but almost no time.
