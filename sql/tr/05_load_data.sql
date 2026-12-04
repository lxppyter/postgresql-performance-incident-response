-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/05_load_data.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/05_load_data.sql

-- =====================================================================
-- 05_load_data.sql
-- Amaç: Yavaş sorguları görünür kılacak büyüklükte veri yüklemek:
--       20.000 müşteri, 1.000.000 sipariş ve 2.500.000 sipariş satırı
--       (yaklaşık 316 MB).
-- Çalıştırma yeri: shop_perf veritabanı, postgres kullanıcısı.
-- Kullanım: 1-5 arasındaki bölümleri birlikte çalıştır (F5). Yaklaşık
--           bir dakika sürer. Sondaki VACUUM komutunu tek başına çalıştır.
--
-- Veri deterministiktir: random() ve now() kullanılmaz.
-- Her çalıştırma birebir aynı satırları üretir. Böylece projeyi
-- yeniden kuran herkes aynı sayıları ve aynı sorgu sonuçlarını alır.
-- =====================================================================


-- 1) 20.000 müşteri
--    example.com, örnekler için ayrılmış bir alan adıdır.
INSERT INTO app.customers (full_name, email, city, created_at)
SELECT 'Test Customer ' || g,
       'customer' || g || '@example.com',
       (ARRAY['Istanbul', 'Ankara', 'Izmir', 'Bursa', 'Antalya'])[1 + g % 5],
       timestamptz '2025-01-01 00:00:00+00' + g * interval '1 minute'
FROM generate_series(1, 20000) AS g;


-- 2) 1.000.000 sipariş: müşteri başına 50, 2025-01-01'den itibaren dakikada bir
--    Her siparişin tutarı burada, 3. bölümde satırlarını üreten formülün
--    aynısıyla hesaplanır. 2. projede bunu sonradan bir UPDATE yapıyordu;
--    1.000.000 satırda o UPDATE geride 1.000.000 ölü satır (dead tuple)
--    bırakırdı.
--    Bu yöntem tablo yeni ve boş olduğu için çalışır: sipariş id'leri
--    1'den başlar, yani sipariş id'si g ile aynıdır.
INSERT INTO app.orders (customer_id, status, total_amount, created_at)
SELECT 1 + g % 20000,
       (ARRAY['pending', 'paid', 'shipped', 'cancelled'])[1 + g % 4],
       t.total,
       timestamptz '2025-01-01 00:00:00+00' + g * interval '1 minute'
FROM generate_series(1, 1000000) AS g
CROSS JOIN LATERAL (
    SELECT sum((1 + (g + i) % 3) * (ARRAY[450, 250, 3200, 900, 1100])[1 + (g + i) % 5]) AS total
    FROM generate_series(1, 1 + g % 4) AS i
) AS t;


-- 3) Her siparişe 1 ile 4 arasında satır: toplam 2.500.000 satır
--    (sipariş id % 4) değeri 0, 1, 2 ve 3'ü eşit sıklıkta verir; ortalama 2,5 olur.
INSERT INTO app.order_items (order_id, product_name, quantity, unit_price)
SELECT o.id,
       (ARRAY['Keyboard', 'Mouse', 'Monitor', 'Headset', 'Webcam'])[1 + (o.id + i) % 5],
       1 + (o.id + i) % 3,
       (ARRAY[450, 250, 3200, 900, 1100])[1 + (o.id + i) % 5]
FROM app.orders AS o
CROSS JOIN generate_series(1, 1 + o.id % 4) AS i;


-- 4) Satır sayılarını kontrol et
SELECT (SELECT count(*) FROM app.customers)   AS customers,
       (SELECT count(*) FROM app.orders)      AS orders,
       (SELECT count(*) FROM app.order_items) AS order_items;
-- Beklenen: 20000 | 1000000 | 2500000


-- 5) Her siparişin tutarının satırlarının toplamıyla aynı olduğunu kontrol et
SELECT count(*) AS wrong_totals
FROM app.orders AS o
JOIN (SELECT order_id, sum(quantity * unit_price) AS items_total
      FROM app.order_items
      GROUP BY order_id) AS s ON s.order_id = o.id
WHERE s.items_total <> o.total_amount;
-- Beklenen: 0


-- 6) Planlayıcı istatistiklerini yenile ve görünürlük haritasını
--    (visibility map) oluştur; ileride index-only scan bunu kullanacak.
--    Bu komutu TEK BAŞINA çalıştır: VACUUM bir transaction bloğu içinde
--    çalışamaz ve pgAdmin birden fazla komut içeren bir seçimi tek
--    transaction olarak gönderir.
VACUUM (ANALYZE) app.customers, app.orders, app.order_items;
