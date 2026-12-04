-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/11_blocking_incident.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/11_blocking_incident.sql

-- =====================================================================
-- 11_blocking_incident.sql
-- Amaç: Canlı bir olayı canlandırmak: bir oturum bir satırı değiştirir
--       ve transaction'ını hiç bitirmez; aynı satırı isteyen sonraki
--       oturum sonsuza kadar bekler. Kimin kimi beklettiğini bul ve
--       sorunu çöz.
-- Çalıştırma yeri: shop_perf veritabanı, postgres kullanıcısı.
-- Kullanım: shop_perf üzerinde ÜÇ Query Tool sekmesi aç ve bu dosyayı
--           her birinde aç. Her bölüm hangi sekmede çalışacağını söyler:
--             [SEKME 1] kilidi tutan oturum ("bekleten")
--             [SEKME 2] bekleyen oturum
--             [SEKME 3] sen, dışarıdan bakan DBA
--           Her bölümü TEK BAŞINA (seç, sonra F5) ve sırayla çalıştır.
--
-- pgAdmin'deki her Query Tool sekmesinin kendi bağlantısı vardır; bu
-- yüzden üç sekme, uygulamanın üç kullanıcısı gibi üç ayrı oturumdur.
--
-- Sonunda hiçbir veri değişmez: her deneme değişikliği geri alınır.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. KISIM: Üç oturuma ad ver
-- application_name, pg_stat_activity'de görünen bir etikettir.
-- Uygulamalar bunu genelde kendileri ayarlar; burada oturumları
-- kolayca bulmamızı sağlıyor.
-- ---------------------------------------------------------------------

-- 1) [SEKME 1]
SET application_name = 'tab1_blocker';
SELECT pg_backend_pid() AS my_pid;

-- 2) [SEKME 2]
SET application_name = 'tab2_waiter';
SELECT pg_backend_pid() AS my_pid;

-- 3) [SEKME 3]
SET application_name = 'tab3_dba';
SELECT pg_backend_pid() AS my_pid;
-- Beklenen: üç farklı sayı. Her sayı sunucudaki bir süreçtir (pid);
-- her bağlantı için bir tane.


-- ---------------------------------------------------------------------
-- 2. KISIM: Olayı oluştur
-- ---------------------------------------------------------------------

-- 4) [SEKME 1] Bir transaction başlat, bir siparişi değiştir ve
--    BİTİRME. Satır artık bu transaction COMMIT veya ROLLBACK ile
--    bitene kadar kilitli. Gerçek hayatta: yarıda kalmış bir script ya
--    da bir araçta BEGIN çalıştırıp öğle yemeğine giden biri.
BEGIN;
UPDATE app.orders SET status = 'paid' WHERE id = 424242;
-- Beklenen: hemen biter ("UPDATE 1"). Transaction açık kalır.

-- 5) [SEKME 2] Aynı siparişi değiştirmeyi dene.
BEGIN;
UPDATE app.orders SET status = 'cancelled' WHERE id = 424242;
-- Beklenen: BİTMEZ. Sekme çalışmaya devam eder: sekme 1'i bekliyor.
-- Çalışır hâlde bırak ve sekme 3'e geç.


-- ---------------------------------------------------------------------
-- 3. KISIM: Sekme 3'ten teşhis
-- ---------------------------------------------------------------------

-- 6) [SEKME 3] shop_perf'teki her oturum ne yapıyor?
--    state: active                = şu anda bir komut çalıştırıyor
--           idle                  = bağlı, hiçbir şey yapmıyor
--           idle in transaction   = bir transaction açık ama hiçbir şey
--                                   çalışmıyor: klasik bekleten
--    wait_event_type = Lock, oturumun bir kilit beklediği anlamına gelir.
--    query, oturumun SON komutudur; idle bir oturumda o komut çoktan
--    bitmiştir.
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
-- Beklenen: tab1_blocker "idle in transaction" (wait_event ClientRead:
-- istemcisinin bir sonraki komutu göndermesini bekliyor), tab2_waiter
-- "active" ve wait_event_type Lock, tab3_dba "active". pgAdmin'in kendi
-- bağlantıları da "idle" olarak görünebilir.

-- 7) [SEKME 3] Kim kimi bekletiyor?
--    pg_blocking_pids(pid), verilen pid'i bekleten pid'leri döndürür.
--    Her (bekleyen oturum, bekleten oturum) çifti için bir satır.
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
-- Beklenen: bir satır: tab2_waiter'ı tab1_blocker bekletiyor ve
-- tab1_blocker "idle in transaction" durumunda.

-- 8) [SEKME 3] İki oturum hangi kilitleri tutuyor veya bekliyor?
--    granted = false, bir oturumun beklediği kilittir.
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
-- Beklenen ilk satır: tab2_waiter, locktype transactionid, mode
-- ShareLock, granted false. Sekme 1'in transaction'ının bitmesini
-- bekliyor: o transaction numarasının granted true olan bir
-- ExclusiveLock satırı var. Diğer satırlar bir UPDATE'in normal
-- kilitleri (tablo ve indeksleri üzerinde RowExclusiveLock).


-- ---------------------------------------------------------------------
-- 4. KISIM: Doğru yoldan çöz
-- Gerçek bir olayda önce bekleten oturumun sahibini bul
-- (application_name, kullanıcı, istemci adresi) ve işini bitirmesini
-- iste. Burada sahibi sensin: sekme 1'e git.
-- ---------------------------------------------------------------------

-- 9) [SEKME 1] Bekleten transaction'ı bitir.
ROLLBACK;
-- Beklenen: sekme 2 aynı anda biter ("UPDATE 1").

-- 10) [SEKME 2] Bekleyen oturumun deneme değişikliğini de geri al.
ROLLBACK;

-- 11) [SEKME 3] 7. bölümü tekrar çalıştır.
-- Beklenen: satır yok. Artık kimse beklemiyor.


-- ---------------------------------------------------------------------
-- 5. KISIM: Son çare: bekleten oturumu dışarıdan sonlandır
-- Sahibi bulunamadığında ve iş beklerken.
-- ---------------------------------------------------------------------

-- 12) Olayı tekrar oluştur: sekme 1'de 4. bölüm, sekme 2'de 5. bölüm.
--     Sonra:

-- 13) [SEKME 3] tab2_waiter'ı bekleten oturumu sonlandır.
--     pg_terminate_backend bütün bağlantıyı kapatır; açık transaction'ı
--     geri alınır, yani bitmemiş işi kaybolur.
--     pg_cancel_backend burada İŞE YARAMAZ: yalnızca ÇALIŞAN bir komutu
--     durdurur, bekleten oturum ise idle durumda.
SELECT bp.pid                     AS terminated_pid,
       pg_terminate_backend(bp.pid) AS terminated
FROM pg_stat_activity AS w
CROSS JOIN LATERAL unnest(pg_blocking_pids(w.pid)) AS bp(pid)
WHERE w.application_name = 'tab2_waiter';
-- Beklenen: bir satır, terminated = true. Sekme 2 hemen biter.

-- 14) [SEKME 2]
ROLLBACK;

-- 15) [SEKME 1] Herhangi bir komut çalıştır, örneğin:
SELECT 1;
-- Beklenen: bir hata: bağlantı bir yönetici komutuyla kapatıldı.
-- pgAdmin yeniden bağlanmayı önerebilir. 4. bölümdeki değişiklik geri
-- alındı.


-- ---------------------------------------------------------------------
-- 6. KISIM (isteğe bağlı): lock_timeout, sonsuza kadar bekleme
-- lock_timeout, bir kilidi sınırdan daha uzun bekleyen komutun
-- vazgeçmesini sağlar. Burada yalnızca bu oturum için ayarlanıyor.
-- ---------------------------------------------------------------------

-- 16) [SEKME 1] Gerekirse yeniden bağlan, sonra 1. ve 4. bölümleri
--     tekrar çalıştır.

-- 17) [SEKME 2] Bir kilidi en fazla 5 saniye bekle.
SET lock_timeout = '5s';
BEGIN;
UPDATE app.orders SET status = 'cancelled' WHERE id = 424242;
-- Beklenen: 5 saniye sonra bir hata: canceling statement due to
-- lock timeout.

-- 18) [SEKME 2] Başarısız transaction'ı kapat ve varsayılana dön.
ROLLBACK;
RESET lock_timeout;

-- 19) [SEKME 1]
ROLLBACK;
