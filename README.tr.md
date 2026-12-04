# PostgreSQL Performans ve Olay Müdahalesi

🇬🇧 [English](README.md) | 🇹🇷 **Türkçe**

Bir PostgreSQL 18 veritabanında yavaş sorguları bulduğum, neden yavaş olduklarını `EXPLAIN ANALYZE` ile açıkladığım, indekslerle düzelttiğim ve sonucu p95 gecikmesi olarak ölçtüğüm uygulamalı bir laboratuvar projesi. Ayrıca canlı bir olayı (diğerlerini bekleten bir oturum) canlandırıp adım adım çözüyorum.

> **Durum:** Devam ediyor. Ortam ve test verisi hazır.
>
> Bu kişisel bir laboratuvar projesidir, üretim ortamı deneyimi değildir. Tüm veriler yapaydır.
>
> **Dil notu:** Reponun ana dili İngilizcedir. SQL dosyalarının Türkçe açıklamalı kopyaları [`sql/tr/`](sql/tr/) klasöründedir; kodları birebir aynıdır.

> 📚 **Bu projeden öğrenmek mi istiyorsun?** [Ders Notları](docs/LEARNING_NOTES.tr.md) ile başla.

## 1. Amaç

"Veritabanı yavaş" bir teşhis değildir. Bu proje:

1. sık yapılan bir tasarım hatasıyla bir veritabanı kurar: indeksi olmayan yabancı anahtar kolonları,
2. tipik sorguların ne kadar yavaş olduğunu ölçer (ortalama ve p95),
3. sebebi `pg_stat_statements` ve `EXPLAIN (ANALYZE, BUFFERS)` ile bulur,
4. uygulamayı durdurmadan düzeltir ve tekrar ölçer,
5. canlı bir olayı yönetir: diğerlerini bekleten bir oturum.

## 2. Ortam

Bu proje [postgresql-secure-administration](https://github.com/lxppyter/postgresql-secure-administration) ile aynı Docker sunucusunu kullanır; kendi veritabanı `shop_perf`'tir. O projedeki roller sunucuda zaten var.

```mermaid
flowchart LR
    A["Windows'ta pgAdmin 4"] -->|"127.0.0.1:5433"| B["Docker'da PostgreSQL 18"]
    B --> C[("shopdb (1. proje)")]
    B --> D[("shop_recovery (2. proje)")]
    B --> E[("shop_perf (bu proje)")]
```

## 3. Uygulama

| Adım | Dosya                                                  | Açıklama                                                          |
| ---- | ------------------------------------------------------ | ----------------------------------------------------------------- |
| 1    | [`sql/tr/01_roles.sql`](sql/tr/01_roles.sql)           | Roller (ilk projeden zaten varsa atla)                            |
| 2    | [`sql/tr/02_database.sql`](sql/tr/02_database.sql)     | `shop_perf` veritabanı                                            |
| 3    | [`sql/tr/03_schema.sql`](sql/tr/03_schema.sql)         | `app` şeması ve üç tablo; yabancı anahtarlar bilerek **indekssiz** |
| 4    | [`sql/tr/04_privileges.sql`](sql/tr/04_privileges.sql) | İlk projedeki gibi en az yetki                                    |
| 5    | [`sql/tr/05_load_data.sql`](sql/tr/05_load_data.sql)   | Deterministik test verisi: 20.000 müşteri, 1.000.000 sipariş, 2.500.000 satır |
| 6    | [`sql/tr/06_explain_baseline.sql`](sql/tr/06_explain_baseline.sql) | Düzeltmeden önce: mevcut indeksler ve dört tipik sorgunun planı (`EXPLAIN ANALYZE, BUFFERS`) |
| 7    | [`sql/tr/07_latency_setup.sql`](sql/tr/07_latency_setup.sql) | Ölçüm aracı: `perf` şeması, ölçüm tablosu ve dört sorguyu defalarca çağıran bir procedure |
| 8    | [`sql/tr/08_measure_latency.sql`](sql/tr/08_measure_latency.sql) | Düzeltmeden önce ve sonra sorgu başına 200 çağrı; ortalama, p50, p95, p99, en büyük değer ve hızlanmayla bir rapor |
| 9    | [`sql/tr/09_pg_stat_statements.sql`](sql/tr/09_pg_stat_statements.sql) | `pg_stat_statements`: aç (bir yeniden başlatma) ve en çok zaman harcayan komutları listele |
| 10   | [`sql/tr/10_create_indexes.sql`](sql/tr/10_create_indexes.sql) | Düzeltme: `CONCURRENTLY` ile oluşturulan üç indeks (yabancı anahtar, bileşik, kısmi), bir index-only scan ve Seq Scan'de kalan bir rapor |
| 11   | [`sql/tr/11_blocking_incident.sql`](sql/tr/11_blocking_incident.sql) | Üç pgAdmin sekmesinde canlı bir olay: bir oturum diğerini bekletiyor; `pg_stat_activity`, `pg_blocking_pids` ve `pg_locks` ile teşhis, `ROLLBACK` ile çözüm, son çare olarak `pg_terminate_backend` ve `lock_timeout` denemesi |
| 12   | [`sql/tr/12_role_timeouts.sql`](sql/tr/12_role_timeouts.sql) | Önlem: `app_user` ve `report_user` için rol bazında zaman sınırları (`lock_timeout`, `statement_timeout`, `idle_in_transaction_session_timeout`); her biri `app_user` olarak denendi |

## 4. Nasıl Yeniden Kurulur

**Gerekenler:** Docker Desktop, pgAdmin 4 ve ilk projedeki `db` servisinin çalışıyor olması.

1. [`sql/tr/01_roles.sql`](sql/tr/01_roles.sql) dosyasını yalnızca roller henüz yoksa `postgres` veritabanında çalıştır.
2. [`sql/tr/02_database.sql`](sql/tr/02_database.sql) dosyasını `postgres` veritabanında tek başına çalıştır.
3. `shop_perf`'e bağlan, sonra [`sql/tr/03_schema.sql`](sql/tr/03_schema.sql) ve [`sql/tr/04_privileges.sql`](sql/tr/04_privileges.sql) dosyalarını çalıştır.
4. [`sql/tr/05_load_data.sql`](sql/tr/05_load_data.sql) dosyasını son komutu olmadan çalıştır (yaklaşık bir dakika), sonra `VACUUM` komutunu tek başına çalıştır.
5. [`sql/tr/06_explain_baseline.sql`](sql/tr/06_explain_baseline.sql) dosyasının her bölümünü ayrı ayrı çalıştır (seç, sonra F5). Her `EXPLAIN`'i iki kez çalıştır ve ikincisini kaydet.
6. [`sql/tr/07_latency_setup.sql`](sql/tr/07_latency_setup.sql) dosyasını bir kez çalıştır (F5).
7. [`sql/tr/09_pg_stat_statements.sql`](sql/tr/09_pg_stat_statements.sql) dosyasının 1–7. bölümlerini her birini tek başına olacak şekilde çalıştır. 4. ve 5. bölümler arasında `db` container'ını Docker Desktop'ta yeniden başlat.
8. [`sql/tr/08_measure_latency.sql`](sql/tr/08_measure_latency.sql) dosyasında 1. bölümü (`before_index` ölçümü, yaklaşık bir dakika) tek başına, sonra raporu (3. bölüm) tek başına çalıştır.
9. [`sql/tr/09_pg_stat_statements.sql`](sql/tr/09_pg_stat_statements.sql) dosyasının 8. bölümünü çalıştır.
10. [`sql/tr/10_create_indexes.sql`](sql/tr/10_create_indexes.sql) dosyasının her bölümünü tek başına çalıştır, sonra [`sql/tr/06_explain_baseline.sql`](sql/tr/06_explain_baseline.sql) dosyasının 2–5. bölümlerini tekrar çalıştır.
11. Sayaçları sıfırla (`09`un 7. bölümü), tekrar ölç (`08`in 2. bölümü, `after_index`), sonra `08`in 3. ve 4. bölümlerini ve `09`un 8. bölümünü çalıştır.
12. `shop_perf` üzerinde üç Query Tool sekmesi aç, [`sql/tr/11_blocking_incident.sql`](sql/tr/11_blocking_incident.sql) dosyasını her birinde aç ve bölümlerini sırayla, her birini belirttiği sekmede çalıştır.
13. [`sql/tr/12_role_timeouts.sql`](sql/tr/12_role_timeouts.sql) dosyasını bölüm bölüm çalıştır: sekme 1 `postgres` olarak, sekme 2 `shop_perf`e yeni bir `app_user` bağlantısı olarak.

Sonuçlar: [performans sonuçları](evidence/performance-results.tr.md) ve [olay raporu](docs/incident-report.tr.md).

**`secrets/` klasörünü asla commit etme.**

## Teknolojiler

PostgreSQL 18 · Docker Compose · pgAdmin 4 · SQL
