-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/06_explain_baseline.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/06_explain_baseline.sql

-- =====================================================================
-- 06_explain_baseline.sql
-- Amaç: Hiçbir düzeltme yapmadan ÖNCE dört tipik uygulama sorgusunun
--       içine bakmak: hangi indeksler var, PostgreSQL hangi planı
--       seçiyor, kaç satırı atıyor ve kaç sayfa okuyor.
-- Çalıştırma yeri: shop_perf veritabanı, postgres kullanıcısı.
-- Kullanım: pgAdmin yalnızca SON komutun sonucunu gösterir.
--           Her seferinde TEK bir bölümü seç ve seçimi çalıştır (F5).
--           Her EXPLAIN'i iki kez çalıştır ve ikincisini kaydet: ilk
--           çalıştırma sayfaları hâlâ belleğe yüklüyor olabilir.
--           10_create_indexes.sql'den sonra, düzeltme sonrası planları
--           karşılaştırmak için 2–5. bölümleri tekrar çalıştır.
--
-- EXPLAIN           planı ve planlayıcının TAHMİNLERİNİ gösterir.
-- EXPLAIN ANALYZE   sorguyu GERÇEKTEN ÇALIŞTIRIR; gerçek süreleri ve
--                   satır sayılarını ekler.
-- BUFFERS           kaç tane 8 kB'lık sayfaya dokunulduğunu ekler:
--                   shared hit  = PostgreSQL'in belleğinde bulundu
--                   shared read = işletim sisteminden okunmak zorunda kaldı
--
-- UYARI: EXPLAIN ANALYZE komutu gerçekten çalıştırır. INSERT, UPDATE
-- veya DELETE ile veri değişir. Onları BEGIN ... ROLLBACK içine al.
-- =====================================================================


-- 1) Hangi indeksler var?
--    pg_indexes, PRIMARY KEY ve UNIQUE kısıtlarının arkasındaki indeksleri
--    de listeler; pgAdmin bunları "Indexes" altında değil "Constraints"
--    altında gösterir.
SELECT tablename, indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'app'
ORDER BY tablename, indexname;
-- Beklenen: 4 satır; hiçbiri orders.customer_id veya order_items.order_id üzerinde değil


-- 2) Sorgu A: "Siparişlerim" sayfası: bir müşterinin son 10 siparişi
--    10 satır döndürür. Bak: Seq Scan, Rows Removed by Filter, Buffers.
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, status, total_amount, created_at
FROM app.orders
WHERE customer_id = 4242
ORDER BY created_at DESC
LIMIT 10;


-- 3) Sorgu B: "Sipariş detayı" sayfası: bir siparişin satırları
--    3 satır döndürür.
EXPLAIN (ANALYZE, BUFFERS)
SELECT product_name, quantity, unit_price
FROM app.order_items
WHERE order_id = 424242;


-- 4) Sorgu C: bir müşterinin siparişleri, satır sayıları ve toplamlarıyla
--    50 satır döndürür. Burada iki yabancı anahtarın da indeksi eksik.
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.id,
       o.created_at,
       count(*)                         AS items,
       sum(i.quantity * i.unit_price)   AS items_total
FROM app.orders AS o
JOIN app.order_items AS i ON i.order_id = o.id
WHERE o.customer_id = 4242
GROUP BY o.id, o.created_at
ORDER BY o.created_at DESC;


-- 5) Sorgu D: operasyon ekranı: belirli bir zamandan önce verilmiş ve
--    hâlâ 'pending' durumunda olan en yeni 20 sipariş (uygulamada
--    örneğin "7 günden eski"). Her çalıştırma aynı sonucu versin diye
--    zaman burada sabit.
--    20 satır döndürür. Siparişlerin dörtte biri 'pending'; sorgu
--    bunların küçük bir kısmına ihtiyaç duyar ama bütün siparişlere
--    bakmak zorundadır.
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, customer_id, total_amount, created_at
FROM app.orders
WHERE status = 'pending'
  AND created_at < timestamptz '2026-06-01 00:00:00+00'
ORDER BY created_at DESC
LIMIT 20;


-- 6) Tablolar 8 kB'lık sayfa olarak ne kadar büyük?
--    Bu sayıları yukarıdaki planların Buffers satırlarıyla karşılaştır.
SELECT relname                                AS table_name,
       relpages                               AS pages,
       pg_size_pretty(pg_relation_size(oid))  AS size
FROM pg_class
WHERE oid IN ('app.orders'::regclass, 'app.order_items'::regclass)
ORDER BY relname;
-- Beklenen: order_items 20834 sayfa (163 MB), orders 8475 sayfa (66 MB)
