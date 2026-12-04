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
| 8    | [`sql/tr/08_measure_latency.sql`](sql/tr/08_measure_latency.sql) | Sorgu başına 200 çağrı ve ortalama, p50, p95, p99 ve en büyük değerle bir rapor |
| 9    | [`sql/tr/09_pg_stat_statements.sql`](sql/tr/09_pg_stat_statements.sql) | `pg_stat_statements`: aç (bir yeniden başlatma) ve en çok zaman harcayan komutları listele |

## 4. Nasıl Yeniden Kurulur

**Gerekenler:** Docker Desktop, pgAdmin 4 ve ilk projedeki `db` servisinin çalışıyor olması.

1. [`sql/tr/01_roles.sql`](sql/tr/01_roles.sql) dosyasını yalnızca roller henüz yoksa `postgres` veritabanında çalıştır.
2. [`sql/tr/02_database.sql`](sql/tr/02_database.sql) dosyasını `postgres` veritabanında tek başına çalıştır.
3. `shop_perf`'e bağlan, sonra [`sql/tr/03_schema.sql`](sql/tr/03_schema.sql) ve [`sql/tr/04_privileges.sql`](sql/tr/04_privileges.sql) dosyalarını çalıştır.
4. [`sql/tr/05_load_data.sql`](sql/tr/05_load_data.sql) dosyasını son komutu olmadan çalıştır (yaklaşık bir dakika), sonra `VACUUM` komutunu tek başına çalıştır.
5. [`sql/tr/06_explain_baseline.sql`](sql/tr/06_explain_baseline.sql) dosyasının her bölümünü ayrı ayrı çalıştır (seç, sonra F5). Her `EXPLAIN`'i iki kez çalıştır ve ikincisini kaydet.
6. [`sql/tr/07_latency_setup.sql`](sql/tr/07_latency_setup.sql) dosyasını bir kez çalıştır (F5).
7. [`sql/tr/09_pg_stat_statements.sql`](sql/tr/09_pg_stat_statements.sql) dosyasının 1–7. bölümlerini her birini tek başına olacak şekilde çalıştır. 4. ve 5. bölümler arasında `db` container'ını Docker Desktop'ta yeniden başlat.
8. [`sql/tr/08_measure_latency.sql`](sql/tr/08_measure_latency.sql) dosyasında önce `CALL`'u tek başına çalıştır (yaklaşık bir dakika), sonra raporu tek başına çalıştır.
9. [`sql/tr/09_pg_stat_statements.sql`](sql/tr/09_pg_stat_statements.sql) dosyasının 8. bölümünü çalıştır.

Sonuçlar: [performans sonuçları](evidence/performance-results.tr.md).

**`secrets/` klasörünü asla commit etme.**

## Teknolojiler

PostgreSQL 18 · Docker Compose · pgAdmin 4 · SQL
