-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/10_create_indexes.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/10_create_indexes.sql

-- =====================================================================
-- 10_create_indexes.sql
-- Amaç: Dört yavaş sorguyu uygulamayı durdurmadan üç indeksle düzeltmek
--       ve bir indeksin beklenmedik bir şeyi değiştirdiği iki duruma
--       bakmak.
-- Çalıştırma yeri: shop_perf veritabanı, postgres kullanıcısı.
-- Kullanım: Her bölümü TEK BAŞINA çalıştır (seç, sonra F5).
--           Bu dosyadan sonra yeni planları görmek için
--           06_explain_baseline.sql'in 2–5. bölümlerini tekrar çalıştır.
--
-- Neden CONCURRENTLY?
--   Düz bir CREATE INDEX, indeks bitene kadar tablodaki her INSERT,
--   UPDATE ve DELETE'i durdurur. Canlı bir sistemde uygulama bekler.
--   CREATE INDEX CONCURRENTLY yazmaların devam etmesine izin verir.
--   Karşılığında daha yavaştır (tabloyu iki kez okur), bir transaction
--   bloğu içinde çalışamaz ve başarısız olursa geride GEÇERSİZ (INVALID)
--   bir indeks bırakır; bu indeks silinmeli (DROP INDEX CONCURRENTLY)
--   ve yeniden oluşturulmalıdır. 4. bölüm bunu kontrol eder.
--
-- İndeksler otomatik olarak tablonun sahibine (shop_owner) aittir.
-- =====================================================================


-- 1) İlk düzeltme: yabancı anahtar kolonu order_items.order_id
--    pg_stat_statements en pahalı iki sorguyu en üste koydu: C ve B.
--    İkisi de bir siparişin satırlarını bulmak için bütün order_items
--    tablosunu okuyor. Bu tek indeks ikisinin de o kısmını düzeltir.
CREATE INDEX CONCURRENTLY idx_order_items_order_id
    ON app.order_items (order_id);


-- 2) Sorgu A: bir müşterinin son 10 siparişi
--    Bileşik bir indeks: önce customer_id (filtre), sonra
--    created_at DESC (sıralama). PostgreSQL müşteriyi bulur ve ilk 10
--    kaydı zaten doğru sırada okur: sıralama gerekmez.
--    Sorgu C de bunun ilk kolonunu, customer_id'yi kullanır.
CREATE INDEX CONCURRENTLY idx_orders_customer_created
    ON app.orders (customer_id, created_at DESC);


-- 3) Sorgu D: bir tarihten önceki en yeni bekleyen siparişler
--    KISMİ (partial) bir indeks: yalnızca WHERE status = 'pending' olan
--    satırları içerir. Bu satırlar tablonun dörtte biri olduğu için
--    indeks de yaklaşık dörtte bir boyuttadır.
--    Yalnızca WHERE koşulunda status = 'pending' bulunan sorgular
--    tarafından kullanılır.
CREATE INDEX CONCURRENTLY idx_orders_pending_created
    ON app.orders (created_at)
    WHERE status = 'pending';


-- 4) Bütün indeksler geçerli mi ve ne kadar büyükler?
--    indisvalid = false, CONCURRENTLY ile oluşturmanın başarısız olduğu
--    anlamına gelir: indeksi sil ve yeniden oluştur.
--    İndeks okumayı hızlandırır, ama disk alanı kullanır ve her INSERT,
--    UPDATE ve DELETE onu da güncellemek zorundadır.
SELECT c.relname                                AS index_name,
       t.relname                                AS table_name,
       i.indisvalid                             AS is_valid,
       pg_relation_size(c.oid) / 8192           AS pages,
       pg_size_pretty(pg_relation_size(c.oid))  AS size
FROM pg_index AS i
JOIN pg_class AS c ON c.oid = i.indexrelid
JOIN pg_class AS t ON t.oid = i.indrelid
JOIN pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'app'
ORDER BY t.relname, c.relname;
-- Beklenen: 7 satır, hepsinde is_valid = true. Üç yeni indeks:
--   idx_order_items_order_id      yaklaşık 38 MB
--   idx_orders_customer_created   yaklaşık 30 MB
--   idx_orders_pending_created    yaklaşık 5,4 MB (kısmi: satırların dörtte biri)


-- 5) Planlayıcı istatistiklerini yenile
ANALYZE app.orders, app.order_items;


-- 6) Index-only scan: 4242 numaralı müşterinin kaç siparişi var?
--    Sorgunun ihtiyaç duyduğu her şey (customer_id) indekste var ve
--    VACUUM tablo sayfalarını visibility map'te "herkese görünür" olarak
--    işaretledi (05_load_data.sql). Bu yüzden PostgreSQL tabloya hiç
--    gitmez.
--    Bak: Index Only Scan, Heap Fetches: 0.
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*)
FROM app.orders
WHERE customer_id = 4242;


-- 7) İndeks her sorguya yardım etmez: en yüksek cirolu 10 müşteri.
--    customer_id'nin artık bir indeksi var, ama bu rapor HER siparişin
--    total_amount değerine ihtiyaç duyuyor. Bütün tabloyu sırayla okumak,
--    bir indeks üzerinden bir milyon kez atlamaktan daha ucuzdur; bu
--    yüzden planlayıcı Seq Scan'de kalır. Bu bir hata değil, doğru seçimdir.
EXPLAIN (ANALYZE, BUFFERS)
SELECT customer_id,
       sum(total_amount) AS revenue
FROM app.orders
GROUP BY customer_id
ORDER BY revenue DESC
LIMIT 10;
