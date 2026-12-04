-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/01_roles.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/01_roles.sql

-- =====================================================================
-- 01_roles.sql
-- Amaç: Bu projenin kullandığı rolleri oluşturmak.
-- Çalıştırma yeri: postgres veritabanı, postgres kullanıcısı.
-- postgresql-secure-administration projesinde bu dosyayı zaten
-- çalıştırdıysan BU DOSYAYI ATLA. Roller tek bir veritabanına değil
-- bütün sunucuya aittir; ilk projenin rolleri zaten var.
-- =====================================================================

-- Giriş yapamayan roller
CREATE ROLE shop_owner NOLOGIN;
CREATE ROLE app_rw NOLOGIN;
CREATE ROLE app_ro NOLOGIN;

-- Giriş yapabilen roller
CREATE ROLE app_user LOGIN;
CREATE ROLE report_user LOGIN;

-- Kullanıcıların gruplara eklenmesi
GRANT app_rw TO app_user;
GRANT app_ro TO report_user;
