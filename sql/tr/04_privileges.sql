-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/04_privileges.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/04_privileges.sql

-- =====================================================================
-- 04_privileges.sql
-- Amaç: Her role yalnızca işi için gereken yetkiyi vermek (least privilege).
-- Çalıştırma yeri: shop_perf veritabanı, postgres kullanıcısı.
--
-- İlk iki projedeki en az yetki (least privilege) düzeninin aynısı.
-- İleride rollere kendi süre sınırlarını vereceğiz (örneğin
-- report_user'a); bu yüzden roller bu veritabanında çalışabilmeli.
--
-- Yetkiler üç katmandadır. Bir kullanıcının tabloya ulaşabilmesi için
-- üçünde de izni olmalı:
--   1) Veritabanı: CONNECT  -> veritabanına bağlanabilir mi?
--   2) Şema:       USAGE    -> şemanın içindeki nesneleri kullanabilir mi?
--   3) Tablo:      SELECT, INSERT, UPDATE, DELETE -> veriyle ne yapabilir?
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1) VERİTABANI KATMANI
-- ---------------------------------------------------------------------

-- PUBLIC, PostgreSQL'deki bütün rolleri temsil eder.
-- Varsayılan olarak herkes her veritabanına bağlanabilir (CONNECT)
-- ve geçici tablo oluşturabilir (TEMPORARY).
-- Önce bu genel izinleri kaldırıyoruz.
REVOKE ALL ON DATABASE shop_perf FROM PUBLIC;

-- Sonra yalnızca iki grup role bağlanma izni veriyoruz.
-- app_user ve report_user bu izni üye oldukları gruptan alır.
GRANT CONNECT ON DATABASE shop_perf TO app_rw, app_ro;


-- ---------------------------------------------------------------------
-- 2) ŞEMA KATMANI
-- ---------------------------------------------------------------------

-- USAGE, app şemasındaki nesneleri adıyla kullanma iznidir.
-- Bu izin olmadan tablo yetkisi olsa bile tabloya ulaşılamaz.
-- CREATE iznini vermiyoruz. Böylece bu roller şemaya yeni tablo ekleyemez.
GRANT USAGE ON SCHEMA app TO app_rw, app_ro;


-- ---------------------------------------------------------------------
-- 3) TABLO KATMANI: Şu an var olan tablolar
-- ---------------------------------------------------------------------

-- Rapor grubu yalnızca okuyabilir.
GRANT SELECT ON ALL TABLES IN SCHEMA app TO app_ro;

-- Uygulama grubu okuyabilir, ekleyebilir ve güncelleyebilir.
-- DELETE yetkisini bilerek vermiyoruz. Uygulama bir siparişi silmek yerine
-- durumunu 'cancelled' yapar. Böylece geçmiş kayıtlar korunur.
-- TRUNCATE (tabloyu boşaltma), REFERENCES ve TRIGGER da verilmiyor.
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA app TO app_rw;

-- Not: "ON ALL TABLES" yalnızca şu an var olan tabloları kapsar.
-- Yarın oluşturulacak bir tabloya bu komutlar uygulanmaz.


-- ---------------------------------------------------------------------
-- 4) VARSAYILAN YETKİLER: Gelecekte oluşturulacak tablolar
-- ---------------------------------------------------------------------

-- ALTER DEFAULT PRIVILEGES, "shop_owner bu şemada yeni bir tablo
-- oluşturduğunda şu yetkileri otomatik ver" kuralıdır.
-- FOR ROLE shop_owner önemlidir. Kural yalnızca shop_owner'ın
-- oluşturduğu tablolara uygulanır. postgres bir tablo oluşturursa
-- bu kural çalışmaz.
ALTER DEFAULT PRIVILEGES FOR ROLE shop_owner IN SCHEMA app
    GRANT SELECT ON TABLES TO app_ro;

ALTER DEFAULT PRIVILEGES FOR ROLE shop_owner IN SCHEMA app
    GRANT SELECT, INSERT, UPDATE ON TABLES TO app_rw;

-- Not: Tablolardaki id sütunları GENERATED ALWAYS AS IDENTITY olduğu için
-- INSERT yapan rollere sequence yetkisi vermemiz gerekmiyor.
-- Eski serial sütunlarda ise ayrıca USAGE ON SEQUENCE yetkisi gerekirdi.
