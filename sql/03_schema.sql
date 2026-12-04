-- =====================================================================
-- 03_schema.sql
-- Purpose: Create the app schema and three tables owned by shop_owner.
--          The tables are the same as in the first two projects.
-- Run in:  shop_perf database, as the postgres user.
-- Turkish version with learning notes: sql/tr/03_schema.sql
--
-- IMPORTANT, and on purpose: the foreign key columns
-- orders.customer_id and order_items.order_id have NO index.
-- PostgreSQL creates an index automatically for a PRIMARY KEY and
-- for a UNIQUE constraint, but NOT for a FOREIGN KEY column.
-- This is one of the most common causes of slow queries, and it is
-- the starting point of this project.
-- =====================================================================

-- Create the schema. Its owner is shop_owner.
CREATE SCHEMA app AUTHORIZATION shop_owner;

-- Switch to the shop_owner role, so that it owns the tables.
SET ROLE shop_owner;

-- Indexes created automatically: customers (id, email).
CREATE TABLE app.customers (
    id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name   text        NOT NULL,
    email       text        NOT NULL UNIQUE,
    city        text,
    created_at  timestamptz NOT NULL DEFAULT now()
);

-- Index created automatically: orders (id) only.
-- customer_id is a foreign key without an index.
CREATE TABLE app.orders (
    id            bigint        GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id   bigint        NOT NULL REFERENCES app.customers (id),
    status        text          NOT NULL DEFAULT 'pending'
                                CHECK (status IN ('pending', 'paid', 'shipped', 'cancelled')),
    total_amount  numeric(12,2) NOT NULL DEFAULT 0 CHECK (total_amount >= 0),
    created_at    timestamptz   NOT NULL DEFAULT now()
);

-- Index created automatically: order_items (id) only.
-- order_id is a foreign key without an index.
CREATE TABLE app.order_items (
    id            bigint        GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id      bigint        NOT NULL REFERENCES app.orders (id),
    product_name  text          NOT NULL,
    quantity      integer       NOT NULL CHECK (quantity > 0),
    unit_price    numeric(10,2) NOT NULL CHECK (unit_price >= 0)
);

-- Switch back to the postgres user.
RESET ROLE;
