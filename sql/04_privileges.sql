-- =====================================================================
-- 04_privileges.sql
-- Purpose: Give each role only the access its job needs (least privilege).
-- Run in:  shop_perf database, as the postgres user.
-- Turkish version with learning notes: sql/tr/04_privileges.sql
--
-- The same least-privilege setup as in the first two projects.
-- A later step gives roles their own time limits (for example,
-- report_user), so the roles must be able to work in this database.
--
-- Privileges work in three layers. To reach a table, a user needs
-- permission at all three:
--   1) Database: CONNECT  -> can it connect to the database?
--   2) Schema:   USAGE    -> can it use the objects inside the schema?
--   3) Table:    SELECT, INSERT, UPDATE, DELETE -> what can it do with the data?
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1) DATABASE LAYER
-- ---------------------------------------------------------------------

-- PUBLIC stands for every role in PostgreSQL.
-- By default, everyone can connect to every database (CONNECT)
-- and create temporary tables (TEMPORARY).
-- First, remove these general privileges.
REVOKE ALL ON DATABASE shop_perf FROM PUBLIC;

-- Then allow only the two group roles to connect.
-- app_user and report_user get this privilege from their group.
GRANT CONNECT ON DATABASE shop_perf TO app_rw, app_ro;


-- ---------------------------------------------------------------------
-- 2) SCHEMA LAYER
-- ---------------------------------------------------------------------

-- USAGE allows a role to refer to objects in the app schema by name.
-- Without it, the table cannot be reached even with table privileges.
-- CREATE is not granted, so these roles cannot add new tables to the schema.
GRANT USAGE ON SCHEMA app TO app_rw, app_ro;


-- ---------------------------------------------------------------------
-- 3) TABLE LAYER: Tables that exist now
-- ---------------------------------------------------------------------

-- The reporting group can only read.
GRANT SELECT ON ALL TABLES IN SCHEMA app TO app_ro;

-- The application group can read, insert and update.
-- DELETE is left out on purpose. The application does not delete an order;
-- it sets its status to 'cancelled', so the history is kept.
-- TRUNCATE (empty the table), REFERENCES and TRIGGER are not granted either.
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA app TO app_rw;

-- Note: "ON ALL TABLES" covers only the tables that exist right now.
-- A table created tomorrow does not get these privileges.


-- ---------------------------------------------------------------------
-- 4) DEFAULT PRIVILEGES: Tables created in the future
-- ---------------------------------------------------------------------

-- ALTER DEFAULT PRIVILEGES is a rule: "when shop_owner creates a new table
-- in this schema, grant these privileges automatically".
-- FOR ROLE shop_owner matters. The rule applies only to tables that
-- shop_owner creates. If postgres creates a table, the rule does not run.
ALTER DEFAULT PRIVILEGES FOR ROLE shop_owner IN SCHEMA app
    GRANT SELECT ON TABLES TO app_ro;

ALTER DEFAULT PRIVILEGES FOR ROLE shop_owner IN SCHEMA app
    GRANT SELECT, INSERT, UPDATE ON TABLES TO app_rw;

-- Note: The id columns are GENERATED ALWAYS AS IDENTITY, so the roles
-- that insert rows do not need sequence privileges.
-- Older serial columns would also need USAGE ON SEQUENCE.
