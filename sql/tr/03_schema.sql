-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/03_schema.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/03_schema.sql

-- =====================================================================
-- 03_schema.sql
-- Amaç: app şemasını ve sahibi shop_owner olan üç tabloyu oluşturmak.
--       Tablolar ilk iki projedekiyle aynıdır.
-- Çalıştırma yeri: shop_perf veritabanı, postgres kullanıcısı.
--
-- ÖNEMLİ ve bilerek yapıldı: yabancı anahtar (foreign key) kolonları
-- orders.customer_id ve order_items.order_id için İNDEKS YOK.
-- PostgreSQL, PRIMARY KEY ve UNIQUE kısıtı için otomatik indeks
-- oluşturur, ama FOREIGN KEY kolonu için OLUŞTURMAZ.
-- Bu, yavaş sorguların en sık sebeplerinden biridir ve bu projenin
-- başlangıç noktasıdır.
-- =====================================================================

-- Şemayı oluşturuyoruz. Sahibi shop_owner.
CREATE SCHEMA app AUTHORIZATION shop_owner;

-- Tabloların sahibi shop_owner olsun diye o role geçiyoruz.
SET ROLE shop_owner;

-- Otomatik oluşan indeksler: customers (id, email).
CREATE TABLE app.customers (
    id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name   text        NOT NULL,
    email       text        NOT NULL UNIQUE,
    city        text,
    created_at  timestamptz NOT NULL DEFAULT now()
);

-- Otomatik oluşan indeks: yalnızca orders (id).
-- customer_id, indeksi olmayan bir yabancı anahtar.
CREATE TABLE app.orders (
    id            bigint        GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id   bigint        NOT NULL REFERENCES app.customers (id),
    status        text          NOT NULL DEFAULT 'pending'
                                CHECK (status IN ('pending', 'paid', 'shipped', 'cancelled')),
    total_amount  numeric(12,2) NOT NULL DEFAULT 0 CHECK (total_amount >= 0),
    created_at    timestamptz   NOT NULL DEFAULT now()
);

-- Otomatik oluşan indeks: yalnızca order_items (id).
-- order_id, indeksi olmayan bir yabancı anahtar.
CREATE TABLE app.order_items (
    id            bigint        GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id      bigint        NOT NULL REFERENCES app.orders (id),
    product_name  text          NOT NULL,
    quantity      integer       NOT NULL CHECK (quantity > 0),
    unit_price    numeric(10,2) NOT NULL CHECK (unit_price >= 0)
);

-- Tekrar postgres kullanıcısına dönüyoruz.
RESET ROLE;
