-- =====================================================================
-- 11_blocking_incident.sql
-- Purpose: Simulate a live incident: one session changes a row and
--          never finishes its transaction, and the next session that
--          wants the same row waits forever. Find who blocks whom,
--          and resolve it.
-- Run in:  shop_perf database, as the postgres user.
-- Usage:   Open THREE Query Tool tabs on shop_perf and open this file
--          in each of them. Every section says which tab runs it:
--            [TAB 1] the session that holds the lock (the "blocker")
--            [TAB 2] the session that waits
--            [TAB 3] you, the DBA, looking from outside
--          Run each section ON ITS OWN (select it, then F5), in order.
--
-- Every pgAdmin Query Tool tab has its own connection, so the three
-- tabs are three separate sessions, like three users of the
-- application.
--
-- No data is changed in the end: every test change is rolled back.
--
-- Turkish version with learning notes: sql/tr/11_blocking_incident.sql
-- =====================================================================


-- ---------------------------------------------------------------------
-- PART 1: Name the three sessions
-- application_name is a label that appears in pg_stat_activity.
-- Applications usually set it; here it makes the sessions easy to find.
-- ---------------------------------------------------------------------

-- 1) [TAB 1]
SET application_name = 'tab1_blocker';
SELECT pg_backend_pid() AS my_pid;

-- 2) [TAB 2]
SET application_name = 'tab2_waiter';
SELECT pg_backend_pid() AS my_pid;

-- 3) [TAB 3]
SET application_name = 'tab3_dba';
SELECT pg_backend_pid() AS my_pid;
-- Expected: three different numbers. Each number is a server process
-- (pid), one per connection.


-- ---------------------------------------------------------------------
-- PART 2: Create the incident
-- ---------------------------------------------------------------------

-- 4) [TAB 1] Start a transaction, change one order and do NOT finish.
--    The row is now locked until this transaction ends with COMMIT or
--    ROLLBACK. In real life: a script that stopped halfway, or someone
--    who ran BEGIN in a tool and went to lunch.
BEGIN;
UPDATE app.orders SET status = 'paid' WHERE id = 424242;
-- Expected: finishes at once ("UPDATE 1"). The transaction stays open.

-- 5) [TAB 2] Try to change the same order.
BEGIN;
UPDATE app.orders SET status = 'cancelled' WHERE id = 424242;
-- Expected: it does NOT finish. The tab keeps running: it waits for
-- tab 1. Leave it running and go to tab 3.


-- ---------------------------------------------------------------------
-- PART 3: Diagnose, from tab 3
-- ---------------------------------------------------------------------

-- 6) [TAB 3] What is every session in shop_perf doing?
--    state: active                = running a statement right now
--           idle                  = connected, doing nothing
--           idle in transaction   = a transaction is open, but nothing
--                                   runs: the classic blocker
--    wait_event_type = Lock means the session waits for a lock.
--    query is the LAST statement of the session; for an idle session
--    it already finished.
SELECT pid,
       application_name,
       state,
       wait_event_type,
       wait_event,
       date_trunc('second', now() - xact_start)    AS transaction_age,
       date_trunc('second', now() - state_change)  AS in_this_state_for,
       left(regexp_replace(query, '\s+', ' ', 'g'), 60)  AS last_query
FROM pg_stat_activity
WHERE datname = 'shop_perf'
  AND backend_type = 'client backend'
ORDER BY xact_start NULLS LAST;
-- Expected: tab1_blocker "idle in transaction" (wait_event ClientRead:
-- it waits for its client to send the next statement), tab2_waiter
-- "active" with wait_event_type Lock, tab3_dba "active". pgAdmin's own
-- connections may also appear, as "idle".

-- 7) [TAB 3] Who blocks whom?
--    pg_blocking_pids(pid) returns the pids that block the given pid.
--    One row per (waiting session, blocking session) pair.
SELECT w.pid                                          AS waiting_pid,
       w.application_name                             AS waiting_app,
       date_trunc('second', now() - w.query_start)    AS waiting_for,
       left(regexp_replace(w.query, '\s+', ' ', 'g'), 60)  AS waiting_query,
       b.pid                                          AS blocking_pid,
       b.application_name                             AS blocking_app,
       b.state                                        AS blocking_state,
       date_trunc('second', now() - b.xact_start)     AS blocking_transaction_age,
       left(regexp_replace(b.query, '\s+', ' ', 'g'), 60)  AS blocking_last_query
FROM pg_stat_activity AS w
CROSS JOIN LATERAL unnest(pg_blocking_pids(w.pid)) AS bp(pid)
JOIN pg_stat_activity AS b ON b.pid = bp.pid
ORDER BY waiting_for DESC;
-- Expected: one row: tab2_waiter is blocked by tab1_blocker, which is
-- "idle in transaction".

-- 8) [TAB 3] Which locks do the two sessions hold or wait for?
--    granted = false is the lock a session is waiting for.
SELECT l.pid,
       a.application_name,
       l.locktype,
       l.relation::regclass  AS relation,
       l.transactionid,
       l.mode,
       l.granted
FROM pg_locks AS l
JOIN pg_stat_activity AS a ON a.pid = l.pid
WHERE a.datname = 'shop_perf'
  AND l.pid <> pg_backend_pid()
ORDER BY l.granted, l.pid, l.locktype;
-- Expected first row: tab2_waiter, locktype transactionid, mode
-- ShareLock, granted false. It waits for the transaction of tab 1 to
-- end: that transaction id has an ExclusiveLock row with granted true.
-- The other rows are normal locks of an UPDATE (RowExclusiveLock on
-- the table and its indexes).


-- ---------------------------------------------------------------------
-- PART 4: Resolve it the right way
-- In a real incident, first find the owner of the blocking session
-- (application_name, user, client address) and ask them to finish.
-- Here you are the owner: go to tab 1.
-- ---------------------------------------------------------------------

-- 9) [TAB 1] End the blocking transaction.
ROLLBACK;
-- Expected: tab 2 finishes at the same moment ("UPDATE 1").

-- 10) [TAB 2] Undo the waiting session's test change too.
ROLLBACK;

-- 11) [TAB 3] Run section 7 again.
-- Expected: no rows. Nobody waits any more.


-- ---------------------------------------------------------------------
-- PART 5: The last resort: end the blocking session from outside
-- When the owner cannot be found and the business is waiting.
-- ---------------------------------------------------------------------

-- 12) Create the incident again: section 4 in tab 1, section 5 in
--     tab 2. Then:

-- 13) [TAB 3] End the session that blocks tab2_waiter.
--     pg_terminate_backend closes the whole connection; its open
--     transaction is rolled back, so its unfinished work is lost.
--     pg_cancel_backend would NOT help here: it only stops a RUNNING
--     statement, and the blocker is idle.
SELECT bp.pid                     AS terminated_pid,
       pg_terminate_backend(bp.pid) AS terminated
FROM pg_stat_activity AS w
CROSS JOIN LATERAL unnest(pg_blocking_pids(w.pid)) AS bp(pid)
WHERE w.application_name = 'tab2_waiter';
-- Expected: one row, terminated = true. Tab 2 finishes at once.

-- 14) [TAB 2]
ROLLBACK;

-- 15) [TAB 1] Run any statement, for example:
SELECT 1;
-- Expected: an error: the connection was closed by an administrator
-- command. pgAdmin may offer to reconnect. The change of section 4 was
-- rolled back.


-- ---------------------------------------------------------------------
-- PART 6 (optional): lock_timeout, do not wait forever
-- lock_timeout makes a statement give up when it waits for a lock
-- longer than the limit. It is set only for this session here.
-- ---------------------------------------------------------------------

-- 16) [TAB 1] Reconnect if needed, then run section 1 and section 4
--     again.

-- 17) [TAB 2] Wait at most 5 seconds for a lock.
SET lock_timeout = '5s';
BEGIN;
UPDATE app.orders SET status = 'cancelled' WHERE id = 424242;
-- Expected: after 5 seconds, an error: canceling statement due to
-- lock timeout.

-- 18) [TAB 2] Close the failed transaction and go back to the default.
ROLLBACK;
RESET lock_timeout;

-- 19) [TAB 1]
ROLLBACK;
