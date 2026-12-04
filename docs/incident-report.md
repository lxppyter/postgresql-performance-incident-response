# Incident Report: Order Updates Blocked by an Open Transaction

🇬🇧 **English** | 🇹🇷 [Türkçe](incident-report.tr.md)

> **Lab note:** This incident was created on purpose in a lab, with [`sql/11_blocking_incident.sql`](../sql/11_blocking_incident.sql), on PostgreSQL 18 in Docker Desktop on my own computer. Three pgAdmin Query Tool tabs played the roles of the sessions. All data is synthetic. The report follows the format of a real post-incident review.

## Summary

A session changed order 424242 inside a transaction and then stopped without `COMMIT` or `ROLLBACK`. It held the row lock for more than three minutes. A second session that wanted to change the same order waited the whole time. The blocker was found with `pg_stat_activity`, `pg_blocking_pids()` and `pg_locks`, and the incident was resolved by ending the open transaction. No data was lost or changed in the end.

## Impact

| Item | Value |
| ---- | ----- |
| Affected work | Changes to order 424242 (one row of `app.orders`) |
| Sessions waiting | 1 |
| Longest wait | 3 min 6 s (at the moment of diagnosis) |
| Other orders | Not affected: a row lock blocks only sessions that need the same row |
| Data | Not changed: both test changes were rolled back; the order kept its original status, `shipped` |

In a real shop, the waiting session would be a customer or a service trying to update that order, and it would hang until a timeout in the application.

## Timeline

Times are relative to the start of the blocking transaction (T). They come from the `transaction_age` and `waiting_for` columns of the diagnostic queries.

| Time | Event |
| ---- | ----- |
| T | Session `tab1_blocker` (pid 9874) runs `BEGIN` and `UPDATE app.orders SET status = 'paid' WHERE id = 424242`, then does nothing. Its state becomes `idle in transaction`. |
| T + 8 s | Session `tab2_waiter` (pid 9876) runs `UPDATE ... SET status = 'cancelled'` on the same order. It does not finish. |
| T + 28 s | `pg_stat_activity`: the blocker is `idle in transaction`, the waiter is `active` with `wait_event_type = Lock`. |
| T + 3 min 14 s | `pg_blocking_pids()`: pid 9876 is blocked by pid 9874; it has been waiting for 3 min 6 s. |
| shortly after | `pg_locks`: the waiter waits for a `ShareLock` on transaction id 912, which belongs to the blocker. |
| resolution | The blocker runs `ROLLBACK`. The waiter finishes at the same moment, and then rolls back its own test change. `pg_blocking_pids()` returns no rows. |

## Evidence

| Screenshot | What it shows |
| ---------- | ------------- |
| [`10_incident_activity.png`](../evidence/10_incident_activity.png) | `pg_stat_activity`: pid 9874 `idle in transaction` (`wait_event` `ClientRead`), pid 9876 `active` waiting on `Lock` / `transactionid` |
| [`11_incident_blocking.png`](../evidence/11_incident_blocking.png) | `pg_blocking_pids()`: one row, waiter 9876 → blocker 9874, waiting 00:03:06, blocker's transaction 00:03:14 old |
| [`12_incident_locks.png`](../evidence/12_incident_locks.png) | `pg_locks`: first row `transactionid` 912, `ShareLock`, `granted = false` for the waiter; the blocker holds `ExclusiveLock` on transaction 912 |
| [`13_incident_terminated.png`](../evidence/13_incident_terminated.png) | The last-resort path: the blocker's connection after `pg_terminate_backend` |
| [`14_lock_timeout.png`](../evidence/14_lock_timeout.png) | With `lock_timeout = '5s'`, the waiting statement fails with *canceling statement due to lock timeout* |

## Root cause

A transaction was opened and left open. An `UPDATE` keeps its row lock until the transaction ends, so the session kept the lock while doing nothing. The waiting session had no time limit, so it would have waited forever.

**Why it was not obvious:** the blocker used no CPU and ran no statement. Its `query` column showed an `UPDATE` that had finished minutes before. Only its state, `idle in transaction`, and its transaction age showed the problem.

## Resolution

1. **Chosen path:** the owner of the blocking session ended the transaction with `ROLLBACK`. The waiter continued at once.
2. **Last resort, also tested:** when the owner cannot be reached, `pg_terminate_backend()` on the blocking pid closes its connection and rolls back its transaction. The waiter continued at once; the blocker's change was lost (the order kept `shipped`). `pg_cancel_backend()` would not have helped: it stops only a running statement, and the blocker was idle.

## Prevention

| Measure | Effect |
| ------- | ------ |
| `idle_in_transaction_session_timeout` for application roles | Ends a session that leaves a transaction open and idle for too long, so the lock is released without a person |
| `lock_timeout` for application roles | A statement gives up after waiting a few seconds and returns an error the application can handle, instead of hanging (tested: section 17) |
| Short transactions in the application | Never wait for a user, a network call or a file inside a transaction |
| Monitoring | Alert when a session is `idle in transaction` for more than a few minutes, or when `pg_blocking_pids()` returns rows for longer than a few seconds |

**Follow-up, done:** the limits are set per role in [`sql/12_role_timeouts.sql`](../sql/12_role_timeouts.sql) (`app_user`: `lock_timeout` 3 s, `statement_timeout` 5 s, `idle_in_transaction_session_timeout` 1 min; `report_user`: 30 s and 5 min), so they apply to every new connection of that role without changing the application.

### Prevention, tested

Each limit was tested with a new `app_user` connection to `shop_perf`. The settings showed `source = 'database user'`, so they came from the role, not from the session.

| Test | Without the limit (the incident) | With the limit |
| ---- | -------------------------------- | -------------- |
| `SELECT pg_sleep(10)` | runs 10 s | cancelled after 5 s: *canceling statement due to statement timeout* |
| `UPDATE` of an order locked by another session | waited more than 3 minutes | cancelled after 3.03 s: *canceling statement due to lock timeout* |
| `BEGIN; UPDATE ...` and then nothing | held the lock until a person acted | after 1 minute PostgreSQL ended the session and rolled back its change; the order stayed `shipped` |

The server log records the reason of the last test:

```text
2026-12-04 23:20:24.341 UTC [14713] user=app_user db=shop_perf client=172.18.0.1 FATAL:  terminating connection due to idle-in-transaction timeout
```

pgAdmin showed only a general "lost the database connection" message; the exact reason is in the log.

| Screenshot | What it shows |
| ---------- | ------------- |
| [`15_role_settings.png`](../evidence/15_role_settings.png) | `pg_db_role_setting`: the limits of `app_user` and `report_user` in `shop_perf` |
| [`16_app_user_settings.png`](../evidence/16_app_user_settings.png) | A new `app_user` connection: the three values with `source = 'database user'` |
| [`17_idle_timeout_watch.png`](../evidence/17_idle_timeout_watch.png) | `pg_stat_activity`: the `app_user` session `idle in transaction`, before the timeout |
| [`18_server_log_idle_timeout.png`](../evidence/18_server_log_idle_timeout.png) | The server log line above |

**A mistake during the test, and how it was found:** after a lost connection, pgAdmin reconnected the test tab as `postgres`, which has none of these limits, so the first idle test did nothing. The watch query on `pg_stat_activity` (filtered on `usename = 'app_user'`) returned no rows, which showed the problem. Lesson: check `current_user` before a test.

## Lessons

- Look for `idle in transaction` first; the blocker is usually the session that does **nothing**.
- `pg_blocking_pids()` answers "who blocks whom" in one query; `pg_locks` explains the lock itself.
- Ask the owner before ending a session. Ending it throws away its work.
