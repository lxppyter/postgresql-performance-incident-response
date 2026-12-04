-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/12_role_timeouts.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/12_role_timeouts.sql

-- =====================================================================
-- 12_role_timeouts.sql
-- Amaç: 11_blocking_incident.sql'deki olayın uzun sürmesini önlemek:
--       uygulama rollerine zaman sınırları vermek; böylece unutulmuş bir
--       transaction'ı veya çok uzun bekleyen bir komutu PostgreSQL
--       kendisi bitirir.
-- Çalıştırma yeri: shop_perf veritabanı. Her bölüm kimin çalıştıracağını
--                  söyler:
--                    [SEKME 1] postgres
--                    [SEKME 2] app_user (yeni bir bağlantı, 4. bölüme bak)
-- Kullanım: Her bölümü TEK BAŞINA (seç, sonra F5) ve sırayla çalıştır.
--
-- Üç sınır:
--   lock_timeout                         TEK bir komutun bir kilidi ne
--                                        kadar bekleyebileceği
--   statement_timeout                    TEK bir komutun toplamda ne
--                                        kadar çalışabileceği
--   idle_in_transaction_session_timeout  bir oturumun açık bir
--                                        transaction'la ne kadar boşta
--                                        kalabileceği; sonra oturum
--                                        sonlandırılır ve transaction'ı
--                                        geri alınır
--
-- ALTER ROLE ... IN DATABASE ... SET, bir rol için bir veritabanında
-- varsayılan bir değer saklar. Uygulamada hiçbir değişiklik yapmadan o
-- rolün oradaki her YENİ girişine uygulanır. Diğer projelerin
-- veritabanlarındaki aynı roller etkilenmez.
--
-- Aşağıdaki testler saniyeler içinde bitsin diye değerler kısa. Gerçek
-- bir sistemde değerler uygulamanın ihtiyaçlarından gelir; örneğin
-- idle_in_transaction_session_timeout için birkaç dakika.
-- =====================================================================


-- 1) [SEKME 1] Şu anda hangi rol bazlı ayarlar var?
SELECT r.rolname     AS role_name,
       d.datname     AS database_name,
       s.setconfig   AS settings
FROM pg_db_role_setting AS s
LEFT JOIN pg_roles    AS r ON r.oid = s.setrole
LEFT JOIN pg_database AS d ON d.oid = s.setdatabase
ORDER BY role_name, database_name;
-- Beklenen: app_user veya report_user için satır yok.


-- 2) [SEKME 1] Sınırları ayarla.
--    app_user uygulamadır: kısa komutlar çalıştırır, asla takılı
--    kalmamalı. lock_timeout, statement_timeout'tan kısa; böylece kilit
--    beklemesi kendi, daha anlaşılır hatasını verir.
ALTER ROLE app_user IN DATABASE shop_perf SET lock_timeout = '3s';
ALTER ROLE app_user IN DATABASE shop_perf SET statement_timeout = '5s';
ALTER ROLE app_user IN DATABASE shop_perf SET idle_in_transaction_session_timeout = '1min';
--    report_user rapor çalıştırır: daha uzun komutlar normaldir, ama bir
--    rapor sonsuza kadar çalışmamalı veya bir transaction'ı açık
--    tutmamalı.
ALTER ROLE report_user IN DATABASE shop_perf SET statement_timeout = '30s';
ALTER ROLE report_user IN DATABASE shop_perf SET idle_in_transaction_session_timeout = '5min';


-- 3) [SEKME 1] 1. bölümü tekrar çalıştır.
-- Beklenen: iki satır: üç ayarlı app_user ve iki ayarlı report_user,
-- ikisi de shop_perf için.


-- 4) [SEKME 2] app_user olarak shop_perf'e YENİ bir bağlantı aç.
--    Ayarlar giriş sırasında okunur: önceden açık olan bağlantılar ve
--    SET ROLE app_user bunları ALMAZ.
--    source = "database user", ayarın ALTER ROLE ... IN DATABASE'den
--    geldiği anlamına gelir.
SELECT current_user,
       name,
       setting,
       unit,
       source
FROM pg_settings
WHERE name IN ('lock_timeout',
               'statement_timeout',
               'idle_in_transaction_session_timeout')
ORDER BY name;
-- Beklenen: current_user app_user; idle_in_transaction_session_timeout
-- 60000 ms, lock_timeout 3000 ms, statement_timeout 5000 ms; hepsinde
-- source "database user".


-- 5) [SEKME 2] statement_timeout: çok uzun süren bir komut.
--    pg_sleep(10) yalnızca 10 saniye bekler.
SELECT pg_sleep(10);
-- Beklenen: 5 saniye sonra bir hata: canceling statement due to
-- statement timeout.


-- 6) [SEKME 1] lock_timeout: olaydaki bekleteni tekrar oluştur.
BEGIN;
UPDATE app.orders SET status = 'paid' WHERE id = 424242;

-- 7) [SEKME 2] Aynı siparişi uygulamanın yapacağı gibi değiştir.
--    BEGIN yok: auto-commit modunda komut kendi transaction'ıdır.
UPDATE app.orders SET status = 'cancelled' WHERE id = 424242;
-- Beklenen: 3 saniye sonra bir hata: canceling statement due to lock
-- timeout. Sınır olmasaydı sekme 1'i sonsuza kadar beklerdi.

-- 8) [SEKME 1] Bekleteni bitir.
ROLLBACK;


-- 9) [SEKME 2] idle_in_transaction_session_timeout: olaydaki unutulmuş
--    transaction, bu sefer app_user olarak.
--    Önce kontrol et: sekme 2'nin bağlantı çubuğunda app_user yazmalı.
--    Kopan bir bağlantıdan sonra pgAdmin postgres olarak yeniden
--    bağlanabilir ve postgres kullanıcısının bu sınırlardan hiçbiri yok.
BEGIN;
UPDATE app.orders SET status = 'paid' WHERE id = 424242;
-- Beklenen: "UPDATE 1". Şimdi bu sekmede HİÇBİR ŞEY yapma. Sekme 1'den
-- 10. bölümle izle.

-- 10) [SEKME 1] app_user oturumunu izle. Bunu 20 saniyede bir çalıştır.
--     idle_for, oturumun son komutundan itibaren sayar. Oturum herhangi
--     bir şey çalıştırdığında sayaç yeniden başlar.
SELECT pid,
       usename                                     AS user_name,
       state,
       date_trunc('second', now() - xact_start)    AS transaction_age,
       date_trunc('second', now() - state_change)  AS idle_for
FROM pg_stat_activity
WHERE usename = 'app_user'
  AND datname = 'shop_perf';
-- Beklenen: "idle in transaction" ve büyüyen bir idle_for: 00:00:20,
-- 00:00:40, ... idle_for bir dakikayı geçince satır kaybolur:
-- PostgreSQL oturumu sonlandırdı.

-- 11) [SEKME 2] 10. bölümde satır kaybolduktan sonra çalıştır:
SELECT status FROM app.orders WHERE id = 424242;
-- Beklenen: bir hata: bağlantı idle-in-transaction zaman aşımı yüzünden
-- sonlandırıldı. pgAdmin yeniden bağlanmayı önerebilir.

-- 12) [SEKME 1] 9. bölümdeki değişiklik kaldı mı?
SELECT status FROM app.orders WHERE id = 424242;
-- Beklenen: shipped, yani ilk durum. PostgreSQL unutulmuş transaction'ı
-- geri aldı ve kilidini kendisi bıraktı.


-- Sınırları daha sonra kaldırmak için (şimdi çalıştırma):
--   ALTER ROLE app_user    IN DATABASE shop_perf RESET ALL;
--   ALTER ROLE report_user IN DATABASE shop_perf RESET ALL;
