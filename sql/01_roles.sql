-- =====================================================================
-- 01_roles.sql
-- Purpose: Create the roles used by this project.
-- Run in:  postgres database, as the postgres user.
-- SKIP THIS FILE if you already ran it in postgresql-secure-administration.
--          Roles belong to the whole server, not to one database, so the
--          roles from the first project already exist.
-- Turkish version with learning notes: sql/tr/01_roles.sql
-- =====================================================================

-- Roles that cannot log in (owner and group roles)
CREATE ROLE shop_owner NOLOGIN;
CREATE ROLE app_rw NOLOGIN;
CREATE ROLE app_ro NOLOGIN;

-- Roles that can log in
-- Passwords are set in pgAdmin, never in this file.
CREATE ROLE app_user LOGIN;
CREATE ROLE report_user LOGIN;

-- Add the users to their groups
GRANT app_rw TO app_user;
GRANT app_ro TO report_user;
