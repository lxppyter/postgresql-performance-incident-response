-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/08_measure_latency.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/08_measure_latency.sql

-- =====================================================================
-- 08_measure_latency.sql
-- Amaç: Dört sorguyu 200'er kez ölçmek ve gecikme dağılımını raporlamak:
--       ortalama, p50, p95, p99 ve en büyük değer.
-- Çalıştırma yeri: shop_perf veritabanı, postgres kullanıcısı.
-- Kullanım: 1. bölüm: CALL'u tek başına çalıştır. İndeks düzeltmesinden
--           önce yaklaşık bir dakika sürer (800 çağrı).
--           2. bölüm: raporu tek başına çalıştır.
--           Aynı dosya düzeltmeden sonra başka bir etiketle tekrar kullanılır.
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


-- 2) Rapor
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
