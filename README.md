# PostgreSQL Performance and Incident Response

🇬🇧 **English** | 🇹🇷 [Türkçe](README.tr.md)

A hands-on lab project in which I find slow queries in a PostgreSQL 18 database, explain why they are slow with `EXPLAIN ANALYZE`, fix them with indexes and measure the result as p95 latency. I also simulate a live incident (a blocked session) and resolve it step by step.

> **Status:** In progress. Environment and test data are ready.
>
> This is a personal lab project, not production experience. All data is synthetic.
>
> **Language note:** English is the main language of this repository. Copies of the SQL files with Turkish learning notes are in [`sql/tr/`](sql/tr/); their code is identical.

> 📚 **Learning from this project?** Start with the [Learning Notes](docs/LEARNING_NOTES.md).

## 1. Goal

"The database is slow" is not a diagnosis. This project:

1. builds a database with a common design mistake: foreign key columns without indexes,
2. measures how slow the typical queries are (average and p95),
3. finds the cause with `pg_stat_statements` and `EXPLAIN (ANALYZE, BUFFERS)`,
4. fixes it without stopping the application, and measures again,
5. handles a live incident: a session that blocks the others.

## 2. Environment

This project uses the same Docker server as [postgresql-secure-administration](https://github.com/lxppyter/postgresql-secure-administration), with its own database, `shop_perf`. The roles from that project already exist on the server.

```mermaid
flowchart LR
    A["pgAdmin 4 on Windows"] -->|"127.0.0.1:5433"| B["PostgreSQL 18 in Docker"]
    B --> C[("shopdb (project 1)")]
    B --> D[("shop_recovery (project 2)")]
    B --> E[("shop_perf (this project)")]
```

## 3. Implementation

| Step | File                                             | Description                                                       |
| ---- | ------------------------------------------------ | ----------------------------------------------------------------- |
| 1    | [`sql/01_roles.sql`](sql/01_roles.sql)           | Roles (skip if they already exist from the first project)         |
| 2    | [`sql/02_database.sql`](sql/02_database.sql)     | `shop_perf` database                                              |
| 3    | [`sql/03_schema.sql`](sql/03_schema.sql)         | `app` schema and three tables; foreign keys **without** indexes, on purpose |
| 4    | [`sql/04_privileges.sql`](sql/04_privileges.sql) | Least-privilege grants, as in the first project                   |
| 5    | [`sql/05_load_data.sql`](sql/05_load_data.sql)   | Deterministic test data: 20,000 customers, 1,000,000 orders, 2,500,000 items |
| 6    | [`sql/06_explain_baseline.sql`](sql/06_explain_baseline.sql) | Before the fix: existing indexes and the plans of four typical queries (`EXPLAIN ANALYZE, BUFFERS`) |
| 7    | [`sql/07_latency_setup.sql`](sql/07_latency_setup.sql) | Measuring tool: a `perf` schema, a samples table and a procedure that calls the four queries many times |
| 8    | [`sql/08_measure_latency.sql`](sql/08_measure_latency.sql) | 200 calls per query, before and after the fix, and a report with average, p50, p95, p99, maximum and the speed-up |
| 9    | [`sql/09_pg_stat_statements.sql`](sql/09_pg_stat_statements.sql) | `pg_stat_statements`: turn it on (one restart) and list the statements that cost the most time |
| 10   | [`sql/10_create_indexes.sql`](sql/10_create_indexes.sql) | The fix: three indexes created with `CONCURRENTLY` (foreign key, composite, partial), an index-only scan and a report that keeps its Seq Scan |
| 11   | [`sql/11_blocking_incident.sql`](sql/11_blocking_incident.sql) | A live incident in three pgAdmin tabs: one session blocks another; diagnose with `pg_stat_activity`, `pg_blocking_pids` and `pg_locks`, resolve with `ROLLBACK`, then with `pg_terminate_backend` as a last resort, and try `lock_timeout` |
| 12   | [`sql/12_role_timeouts.sql`](sql/12_role_timeouts.sql) | Prevention: per-role time limits (`lock_timeout`, `statement_timeout`, `idle_in_transaction_session_timeout`) for `app_user` and `report_user`, each tested as `app_user` |

## 4. How to Reproduce

**Requirements:** Docker Desktop, pgAdmin 4, and the `db` service from the first project running.

1. Run [`sql/01_roles.sql`](sql/01_roles.sql) in the `postgres` database only if the roles do not exist yet.
2. Run [`sql/02_database.sql`](sql/02_database.sql) on its own in the `postgres` database.
3. Connect to `shop_perf`, then run [`sql/03_schema.sql`](sql/03_schema.sql) and [`sql/04_privileges.sql`](sql/04_privileges.sql).
4. Run [`sql/05_load_data.sql`](sql/05_load_data.sql) without its last statement (about a minute), then run the `VACUUM` statement on its own.
5. Run each section of [`sql/06_explain_baseline.sql`](sql/06_explain_baseline.sql) on its own (select it, then F5). Run each `EXPLAIN` twice and record the second run.
6. Run [`sql/07_latency_setup.sql`](sql/07_latency_setup.sql) once (F5).
7. Run sections 1–7 of [`sql/09_pg_stat_statements.sql`](sql/09_pg_stat_statements.sql), each on its own. Restart the `db` container in Docker Desktop between sections 4 and 5.
8. In [`sql/08_measure_latency.sql`](sql/08_measure_latency.sql), run section 1 (the `before_index` measurement, about a minute) on its own, then the report (section 3) on its own.
9. Run section 8 of [`sql/09_pg_stat_statements.sql`](sql/09_pg_stat_statements.sql).
10. Run each section of [`sql/10_create_indexes.sql`](sql/10_create_indexes.sql) on its own, then sections 2–5 of [`sql/06_explain_baseline.sql`](sql/06_explain_baseline.sql) again.
11. Reset the counters (section 7 of `09`), measure again (section 2 of `08`, `after_index`), then run sections 3 and 4 of `08` and section 8 of `09`.
12. Open three Query Tool tabs on `shop_perf`, open [`sql/11_blocking_incident.sql`](sql/11_blocking_incident.sql) in each, and run its sections in order, each in the tab it names.
13. Run [`sql/12_role_timeouts.sql`](sql/12_role_timeouts.sql) section by section: tab 1 as `postgres`, tab 2 as a new `app_user` connection to `shop_perf`.

Results: [performance results](evidence/performance-results.md) and the [incident report](docs/incident-report.md).

**Never commit the `secrets/` folder.**

## Tech Stack

PostgreSQL 18 · Docker Compose · pgAdmin 4 · SQL
