-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/08_measure_latency.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/08_measure_latency.sql

-- =====================================================================
-- 08_measure_latency.sql
-- Amaç: Dört sorguyu 200'er kez ölçmek ve gecikme dağılımını raporlamak:
--       ortalama, p50, p95, p99 ve en büyük değer.
-- Çalıştırma yeri: shop_perf veritabanı, postgres kullanıcısı.
-- Kullanım: Her bölümü TEK BAŞINA çalıştır.
--           1. bölüm: düzeltmeden önce. Yaklaşık bir dakika (800 çağrı).
--           2. bölüm: 10_create_indexes.sql'den sonra. Yaklaşık bir saniye.
--           3. bölüm: rapor. 4. bölüm: önce ve sonra yan yana.
--
-- Yüzdelikler: bütün süreleri en hızlıdan en yavaşa sırala.
--   p50 (medyan) = ortadaki değer: tipik bir çağrı
--   p95          = çağrıların %95'i bu değerde veya altında
--   p99          = çağrıların %99'u bu değerde veya altında
--   max          = en yavaş tek çağrı (p100)
-- percentile_disc listede gerçekten yer alan bir değer döndürür; bu da
-- "sıralı listedeki konum" fikriyle örtüşür.
--
-- Bunlar sunucu tarafı sürelerdir, PostgreSQL'in içinde ölçülür. Ağ ve
-- uygulama bunun üstüne kendi sürelerini ekler.
-- =====================================================================


-- 1) Ölç. Her yeni ölçüm için yeni bir etiket kullan; aynı etiketi
--    tekrar çalıştırmak eski ölçümlerini siler.
CALL perf.measure_latency('before_index', 200);


-- 2) Düzeltmeden sonra (10_create_indexes.sql) yeni bir etiketle tekrar ölç.
--    Aynı sorgular, aynı değerler, aynı çağrı sayısı: yalnızca indeksler farklı.
CALL perf.measure_latency('after_index', 200);


-- 3) Rapor
SELECT run_label,
       query_name,
       count(*)                                                          AS calls,
       round(avg(duration_ms), 2)                                        AS avg_ms,
       round(percentile_disc(0.50) WITHIN GROUP (ORDER BY duration_ms), 2) AS p50_ms,
       round(percentile_disc(0.95) WITHIN GROUP (ORDER BY duration_ms), 2) AS p95_ms,
       round(percentile_disc(0.99) WITHIN GROUP (ORDER BY duration_ms), 2) AS p99_ms,
       round(max(duration_ms), 2)                                        AS max_ms,
       sum(rows_returned)                                                AS rows_returned
FROM perf.latency_samples
GROUP BY run_label, query_name
ORDER BY run_label, query_name;
-- 200 çağrı için beklenen rows_returned: A 2000, B 500, C 10000, D 4000


-- 4) Önce ve sonra yan yana
--    times_faster = önceki p95 / sonraki p95: yavaş kuyruğun kaç kat
--    hızlandığı.
WITH s AS (
    SELECT run_label,
           query_name,
           percentile_disc(0.50) WITHIN GROUP (ORDER BY duration_ms) AS p50,
           percentile_disc(0.95) WITHIN GROUP (ORDER BY duration_ms) AS p95
    FROM perf.latency_samples
    WHERE run_label IN ('before_index', 'after_index')
    GROUP BY run_label, query_name
)
SELECT b.query_name,
       round(b.p50, 2)          AS p50_before_ms,
       round(a.p50, 2)          AS p50_after_ms,
       round(b.p95, 2)          AS p95_before_ms,
       round(a.p95, 2)          AS p95_after_ms,
       round(b.p95 / a.p95, 0)  AS p95_times_faster
FROM s AS b
JOIN s AS a ON a.query_name = b.query_name
WHERE b.run_label = 'before_index'
  AND a.run_label = 'after_index'
ORDER BY b.query_name;
-- Beklenen: 4 satır. Her sorgu kat kat hızlı; en az C hızlanır, çünkü
-- hâlâ 50 siparişi ve onların satırlarını okur.
