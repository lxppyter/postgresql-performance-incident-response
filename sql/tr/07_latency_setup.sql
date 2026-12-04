-- Türkçe açıklamalı öğrenme kopyası.
-- Kod, sql/07_latency_setup.sql dosyasıyla aynıdır; yalnızca açıklamalar Türkçedir.
-- English version: sql/07_latency_setup.sql

-- =====================================================================
-- 07_latency_setup.sql
-- Amaç: Küçük bir ölçüm aracı kurmak: her çağrının süresini saklayan
--       bir tablo ve 06_explain_baseline.sql'deki dört sorguyu farklı
--       değerlerle defalarca çağıran bir procedure.
-- Çalıştırma yeri: shop_perf veritabanı, postgres kullanıcısı.
-- Kullanım: Dosyanın tamamını bir kez çalıştır (F5). Yalnızca nesneleri
--           oluşturur; ölçümün kendisi 08_measure_latency.sql ile başlar.
--           Şema ve tablo zaten varsa (örneğin bu dosyanın D sorgusu
--           olmayan bir sürümünden), yalnızca 3. bölümü çalıştır:
--           procedure'ü yenisiyle değiştirir.
--
-- Bir EXPLAIN ANALYZE TEK bir çağrıyı gösterir. Kullanıcılar ise birçok
-- çağrının dağılımını hisseder: çoğu hızlıdır, bazıları yavaştır.
-- Yüzdelikler (p50, p95, p99) bu dağılımı anlatır.
-- =====================================================================


-- 1) Ölçüm araçları için ayrı bir şema.
--    Sahibi postgres'tir ve hiçbir uygulama rolüne erişim verilmez:
--    bu bir DBA aracıdır, uygulamanın parçası değildir.
CREATE SCHEMA perf;


-- 2) Ölçülen her çağrı için bir satır
CREATE TABLE perf.latency_samples (
    id             bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_label      text        NOT NULL,   -- örn. 'before_index', 'after_index'
    query_name     text        NOT NULL,   -- 06_explain_baseline.sql'deki gibi A, B, C veya D
    call_no        integer     NOT NULL,
    param          bigint      NOT NULL,   -- kullanılan customer_id veya order_id;
                                           -- D için 2025-01-01'den sonraki dakika
    rows_returned  bigint      NOT NULL,
    duration_ms    numeric     NOT NULL,
    measured_at    timestamptz NOT NULL DEFAULT clock_timestamp()
);


-- 3) Çağrıları yapan procedure
--    clock_timestamp() çağrıldığı andaki gerçek saati döndürür.
--    now() işe yaramazdı: transaction'ın başlangıç saatini döndürür ve
--    bu procedure içindeki her çağrı için aynıdır (2. projede gördüğümüz gibi).
--
--    Değerler deterministiktir ama bütün tabloya yayılır:
--    (n * 7919) % 20000, 1, 2, 3 diye saymak yerine atlayarak ilerler;
--    böylece her çağrı farklı bir müşteri veya sipariş arar.
--
--    EXECUTE ... USING değeri bir uygulamanın yapacağı gibi parametre
--    olarak gönderir. GET DIAGNOSTICS kaç satır döndüğünü okur.
--
--    Aynı etiket tekrar çalıştırılırsa eski ölçümleri silinir; böylece
--    tekrarlanan bir ölçüm öncekiyle asla karışmaz.
CREATE OR REPLACE PROCEDURE perf.measure_latency(p_label text, p_calls integer DEFAULT 200)
LANGUAGE plpgsql
AS $$
DECLARE
    n          integer;
    v_param    bigint;
    v_rows     bigint;
    v_started  timestamptz;
BEGIN
    DELETE FROM perf.latency_samples WHERE run_label = p_label;

    FOR n IN 1 .. p_calls LOOP

        -- Sorgu A: bir müşterinin son 10 siparişi
        v_param   := 1 + (n * 7919) % 20000;
        v_started := clock_timestamp();
        EXECUTE 'SELECT id, status, total_amount, created_at
                 FROM app.orders
                 WHERE customer_id = $1
                 ORDER BY created_at DESC
                 LIMIT 10'
        USING v_param;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        INSERT INTO perf.latency_samples (run_label, query_name, call_no, param, rows_returned, duration_ms)
        VALUES (p_label, 'A', n, v_param, v_rows,
                extract(epoch FROM clock_timestamp() - v_started) * 1000);

        -- Sorgu B: bir siparişin satırları
        v_param   := 1 + (n * 104729) % 1000000;
        v_started := clock_timestamp();
        EXECUTE 'SELECT product_name, quantity, unit_price
                 FROM app.order_items
                 WHERE order_id = $1'
        USING v_param;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        INSERT INTO perf.latency_samples (run_label, query_name, call_no, param, rows_returned, duration_ms)
        VALUES (p_label, 'B', n, v_param, v_rows,
                extract(epoch FROM clock_timestamp() - v_started) * 1000);

        -- Sorgu C: bir müşterinin siparişleri, satır sayıları ve toplamlarıyla
        v_param   := 1 + (n * 7919) % 20000;
        v_started := clock_timestamp();
        EXECUTE 'SELECT o.id, o.created_at, count(*), sum(i.quantity * i.unit_price)
                 FROM app.orders AS o
                 JOIN app.order_items AS i ON i.order_id = o.id
                 WHERE o.customer_id = $1
                 GROUP BY o.id, o.created_at
                 ORDER BY o.created_at DESC'
        USING v_param;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        INSERT INTO perf.latency_samples (run_label, query_name, call_no, param, rows_returned, duration_ms)
        VALUES (p_label, 'C', n, v_param, v_rows,
                extract(epoch FROM clock_timestamp() - v_started) * 1000);

        -- Sorgu D: belirli bir zamandan önceki en yeni 20 bekleyen sipariş.
        --          Zaman, 2025-01-01'den yaklaşık bir hafta ile 23 ay
        --          sonrası arasında değişir; böylece her zaman yeterli satır olur.
        v_param   := 10000 + (n * 7919) % 990000;
        v_started := clock_timestamp();
        EXECUTE 'SELECT id, customer_id, total_amount, created_at
                 FROM app.orders
                 WHERE status = ''pending''
                   AND created_at < $1
                 ORDER BY created_at DESC
                 LIMIT 20'
        USING timestamptz '2025-01-01 00:00:00+00' + v_param * interval '1 minute';
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        INSERT INTO perf.latency_samples (run_label, query_name, call_no, param, rows_returned, duration_ms)
        VALUES (p_label, 'D', n, v_param, v_rows,
                extract(epoch FROM clock_timestamp() - v_started) * 1000);

    END LOOP;
END;
$$;
