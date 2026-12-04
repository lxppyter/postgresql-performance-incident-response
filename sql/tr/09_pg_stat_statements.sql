-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/09_pg_stat_statements.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/09_pg_stat_statements.sql

-- =====================================================================
-- 09_pg_stat_statements.sql
-- Amaç: pg_stat_statements'ı açmak ve sunucuya en çok zaman kaybettiren
--       sorguları onunla bulmak.
-- Çalıştırma yeri: 1–4. bölümler: shop_perf veritabanı, postgres kullanıcısı.
--                  5–8. bölümler: yeniden başlatmadan sonra shop_perf.
-- Kullanım: Her bölümü TEK BAŞINA çalıştır (seç, sonra F5).
--           4. ve 5. bölümler arasında db container'ını Docker Desktop'ta
--           yeniden başlat. 7. ve 8. bölümler arasında
--           08_measure_latency.sql'deki CALL'u çalıştır.
--
-- Gerçek bir olayda kimse sana yavaş sorguları getirip vermez. Açılacak
-- ilk araç budur: pg_stat_statements her sorgu KALIBI için bir satır
-- tutar (değerler $1, $2, ... ile değiştirilir): çağrı sayısı, toplam ve
-- ortalama süre, satırlar ve okunan sayfalar.
--
-- Eklenti sunucu BAŞLARKEN yüklenmelidir (shared_preload_libraries); bu
-- yüzden bir kez yeniden başlatma gerekir. Ayar bütün sunucu içindir:
-- diğer projelerin veritabanları değişmez, ama onların sorguları da
-- sayılır.
-- =====================================================================


-- 1) Başlangıçta şu an ne yükleniyor?
SHOW shared_preload_libraries;
-- Beklenen: boş bir değer.
-- Boş DEĞİLSE 2. bölümü olduğu gibi çalıştırma: pg_stat_statements'ı
-- mevcut listeye virgülle ayırarak ekle.


-- 2) Eklentiyi bir sonraki başlangıçta yükle. TEK BAŞINA çalıştır:
--    ALTER SYSTEM bir transaction bloğu içinde çalışamaz.
--    ALTER SYSTEM, veri volume'undaki postgresql.auto.conf dosyasına
--    yazar; ayar yeniden başlatmalardan sonra da kalır.
ALTER SYSTEM SET shared_preload_libraries = 'pg_stat_statements';


-- 3) İç içe komutları da say. TEK BAŞINA çalıştır.
--    Varsayılan değer olan 'top', yalnızca istemcinin gönderdiği komutu
--    sayar. Bizim sorgularımız bir procedure'ün İÇİNDE çalışıyor; 'top'
--    yalnızca CALL'u gösterirdi. 'all', fonksiyon ve procedure içindeki
--    komutları da sayar.
ALTER SYSTEM SET pg_stat_statements.track = 'all';


-- 4) postgresql.auto.conf dosyasına ne yazıldığını kontrol et.
--    pg_file_settings yapılandırma dosyalarını şu anki halleriyle okur;
--    "applied", çalışan sunucunun değeri kullanıp kullanmadığını söyler.
SELECT name, setting, applied, error
FROM pg_file_settings
WHERE sourcefile LIKE '%postgresql.auto.conf'
ORDER BY name;
-- Beklenen: 2 satır.
--   pg_stat_statements.track  all                 applied = true
--   shared_preload_libraries  pg_stat_statements  applied = false,
--     error = "setting could not be applied": yeniden başlatma gerekiyor.


-- ---------------------------------------------------------------------
-- ŞİMDİ: Docker Desktop > Containers > db > Restart.
-- Açık bütün bağlantılar kapanır. Container tekrar çalışınca pgAdmin'de
-- shop_perf üzerinde yeni bir Query Tool aç.
-- ---------------------------------------------------------------------


-- 5) Ayarların etkin olduğunu kontrol et
SELECT name, setting
FROM pg_settings
WHERE name IN ('shared_preload_libraries', 'pg_stat_statements.track')
ORDER BY name;
-- Beklenen: pg_stat_statements.track = all,
--           shared_preload_libraries = pg_stat_statements


-- 6) Eklentiyi bu veritabanında oluştur.
--    Bu, pg_stat_statements görünümünü ve fonksiyonlarını oluşturur.
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;


-- 7) Sıfırdan başla; böylece liste yalnızca ölçümü gösterir.
SELECT pg_stat_statements_reset();


-- ---------------------------------------------------------------------
-- ŞİMDİ: 08_measure_latency.sql'in 1. bölümünü (CALL) tek başına çalıştır.
-- ---------------------------------------------------------------------


-- 8) Bu veritabanında en çok zamanı hangi komutlar harcıyor?
--    total_ms       = calls x mean_ms: sorgunun sunucuya toplam maliyeti
--    pages_per_call = çağrı başına dokunulan 8 kB'lık sayfa (shared hit + read)
--    toplevel       = istemcinin gönderdiği komut (CALL) için true,
--                     onun içinde çalışan komutlar için false
SELECT toplevel,
       calls,
       round(total_exec_time::numeric, 0)                                AS total_ms,
       round(mean_exec_time::numeric, 2)                                 AS mean_ms,
       round((shared_blks_hit + shared_blks_read)::numeric / calls, 0)   AS pages_per_call,
       round(rows::numeric / calls, 1)                                   AS rows_per_call,
       left(regexp_replace(query, '\s+', ' ', 'g'), 80)                  AS query
FROM pg_stat_statements
WHERE dbid = (SELECT oid FROM pg_database WHERE datname = current_database())
ORDER BY total_exec_time DESC
LIMIT 10;
-- Beklenen: en üstte CALL (diğer hepsini içerir), sonra 200'er çağrıyla
-- dört sorgu. pages_per_call değerleri 06_explain_baseline.sql'deki
-- tablo boyutlarına yakın: her çağrı bütün tabloyu okuyor.
-- perf.latency_samples'a yapılan INSERT de listede: 800 çağrı, ama
-- neredeyse hiç zaman yok.
