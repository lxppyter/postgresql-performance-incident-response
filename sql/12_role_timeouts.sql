-- =====================================================================
-- 12_role_timeouts.sql
-- Purpose: Prevent the incident of 11_blocking_incident.sql from
--          lasting long: give the application roles time limits, so
--          PostgreSQL itself ends a forgotten transaction or a
--          statement that waits too long.
-- Run in:  shop_perf database. Every section says who runs it:
--            [TAB 1] postgres
--            [TAB 2] app_user (a new connection, see section 4)
-- Usage:   Run each section ON ITS OWN (select it, then F5), in order.
-- Turkish version with learning notes: sql/tr/12_role_timeouts.sql
--
-- The three limits:
--   lock_timeout                         how long ONE statement may wait
--                                        for a lock
--   statement_timeout                    how long ONE statement may run
--                                        in total
--   idle_in_transaction_session_timeout  how long a session may sit idle
--                                        with an open transaction; then
--                                        the session is ended and its
--                                        transaction rolled back
--
-- ALTER ROLE ... IN DATABASE ... SET stores a default for one role in
-- one database. It applies to every NEW login of that role there, with
-- no change in the application. The same roles in the other projects'
-- databases are not affected.
--
-- The values are short so that the tests below take seconds. In a real
-- system they come from the application's needs, for example a few
-- minutes for idle_in_transaction_session_timeout.
-- =====================================================================


-- 1) [TAB 1] Which per-role settings exist now?
SELECT r.rolname     AS role_name,
       d.datname     AS database_name,
       s.setconfig   AS settings
FROM pg_db_role_setting AS s
LEFT JOIN pg_roles    AS r ON r.oid = s.setrole
LEFT JOIN pg_database AS d ON d.oid = s.setdatabase
ORDER BY role_name, database_name;
-- Expected: no rows for app_user or report_user.


-- 2) [TAB 1] Set the limits.
--    app_user is the application: short statements, it must never hang.
--    lock_timeout is shorter than statement_timeout, so a lock wait
--    gives its own, clearer error.
ALTER ROLE app_user IN DATABASE shop_perf SET lock_timeout = '3s';
ALTER ROLE app_user IN DATABASE shop_perf SET statement_timeout = '5s';
ALTER ROLE app_user IN DATABASE shop_perf SET idle_in_transaction_session_timeout = '1min';
--    report_user runs reports: longer statements are normal, but a
--    report must not run forever or keep a transaction open.
ALTER ROLE report_user IN DATABASE shop_perf SET statement_timeout = '30s';
ALTER ROLE report_user IN DATABASE shop_perf SET idle_in_transaction_session_timeout = '5min';


-- 3) [TAB 1] Run section 1 again.
-- Expected: two rows: app_user with three settings and report_user
-- with two, both for shop_perf.


-- 4) [TAB 2] Open a NEW connection as app_user to shop_perf.
--    The settings are read at login: connections that were already open
--    and SET ROLE app_user do NOT get them.
--    source = "database user" means: from ALTER ROLE ... IN DATABASE.
SELECT current_user,
       name,
       setting,
       unit,
       source
FROM pg_settings
WHERE name IN ('lock_timeout',
               'statement_timeout',
               'idle_in_transaction_session_timeout')
ORDER BY name;
-- Expected: current_user app_user; idle_in_transaction_session_timeout
-- 60000 ms, lock_timeout 3000 ms, statement_timeout 5000 ms, all with
-- source "database user".


-- 5) [TAB 2] statement_timeout: a statement that takes too long.
--    pg_sleep(10) just waits 10 seconds.
SELECT pg_sleep(10);
-- Expected: after 5 seconds, an error: canceling statement due to
-- statement timeout.


-- 6) [TAB 1] lock_timeout: create the blocker of the incident again.
BEGIN;
UPDATE app.orders SET status = 'paid' WHERE id = 424242;

-- 7) [TAB 2] Change the same order, as the application would.
--    No BEGIN: in auto-commit mode the statement is its own transaction.
UPDATE app.orders SET status = 'cancelled' WHERE id = 424242;
-- Expected: after 3 seconds, an error: canceling statement due to lock
-- timeout. Without the limit it would wait for tab 1 forever.

-- 8) [TAB 1] End the blocker.
ROLLBACK;


-- 9) [TAB 2] idle_in_transaction_session_timeout: the forgotten
--    transaction of the incident, this time as app_user.
--    Check first: the connection bar of tab 2 must show app_user.
--    After a lost connection, pgAdmin may reconnect as postgres, and
--    the postgres user has none of these limits.
BEGIN;
UPDATE app.orders SET status = 'paid' WHERE id = 424242;
-- Expected: "UPDATE 1". Now do NOTHING in this tab. Watch it from
-- tab 1 with section 10.

-- 10) [TAB 1] Watch the app_user session. Run this every 20 seconds.
--     idle_for counts from the session's last statement. The timer
--     starts again whenever the session runs anything.
SELECT pid,
       usename                                     AS user_name,
       state,
       date_trunc('second', now() - xact_start)    AS transaction_age,
       date_trunc('second', now() - state_change)  AS idle_for
FROM pg_stat_activity
WHERE usename = 'app_user'
  AND datname = 'shop_perf';
-- Expected: "idle in transaction", and idle_for grows: 00:00:20,
-- 00:00:40, ... When idle_for passes one minute, the row disappears:
-- PostgreSQL ended the session.

-- 11) [TAB 2] After the row has disappeared in section 10, run:
SELECT status FROM app.orders WHERE id = 424242;
-- Expected: an error: the connection was ended because of the
-- idle-in-transaction timeout. pgAdmin may offer to reconnect.

-- 12) [TAB 1] Was the change of section 9 kept?
SELECT status FROM app.orders WHERE id = 424242;
-- Expected: shipped, the original status. PostgreSQL rolled back the
-- forgotten transaction and released its lock by itself.


-- To remove the limits later (do not run now):
--   ALTER ROLE app_user    IN DATABASE shop_perf RESET ALL;
--   ALTER ROLE report_user IN DATABASE shop_perf RESET ALL;
