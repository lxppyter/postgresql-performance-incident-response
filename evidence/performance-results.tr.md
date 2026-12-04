# Performans Sonuçları

🇬🇧 [English](performance-results.md) | 🇹🇷 **Türkçe**

Performans çalışmasının ölçümleri. Her bölüm, ilgili adım yapıldıkça doldurulur.

## 1. Test verisi

[`sql/tr/05_load_data.sql`](../sql/tr/05_load_data.sql) ile yüklendi. Ekran görüntüleri: [`01_setup.png`](01_setup.png), [`02_row_counts.png`](02_row_counts.png)

| Öğe | Değer |
| --- | ----- |
| customers / orders / order_items | 20.000 / 1.000.000 / 2.500.000 satır |
| Tutarı satırlarıyla uyuşmayan sipariş | 0 |
| Yükleme süresi (pgAdmin'de 1–5. bölümler) | 38,4 sn |
| 8 kB'lık sayfa olarak tablo boyutu | `orders` 8.475 (66 MB), `order_items` 20.834 (163 MB) |
| `app` şemasındaki indeksler | 4, hepsi `PRIMARY KEY` ve `UNIQUE` kısıtlarından; hiçbiri `orders.customer_id` veya `order_items.order_id` üzerinde değil |

pgAdmin kısıtların arkasındaki indeksleri *Constraints* altında listeler; bu yüzden `orders` tablosunun *Indexes* düğümü boş görünür. `pg_indexes` hepsini gösterir.

## 2. Düzeltmeden önce sorgu planları

[`sql/tr/06_explain_baseline.sql`](../sql/tr/06_explain_baseline.sql), her sorgunun ikinci çalıştırması. Ekran görüntüleri: [`03_explain_orders_by_customer.png`](03_explain_orders_by_customer.png), [`03_explain_items_by_order.png`](03_explain_items_by_order.png), [`03_explain_join_1.png`](03_explain_join_1.png), [`03_explain_join_2.png`](03_explain_join_2.png)

| Sorgu | Dönen | Plan | Okunup atılan satır | Çalışma süresi |
| ----- | ----- | ---- | ------------------- | -------------- |
| A: bir müşterinin son 10 siparişi | 10 satır | `orders` üzerinde Parallel Seq Scan (3 süreç) | süreç başına 333.317 × 3 ≈ 1.000.000 | 34,8 ms |
| B: bir siparişin satırları | 3 satır | `order_items` üzerinde Parallel Seq Scan | 3'ü dışında 2.500.000 satırın hepsi | 76,1 ms |
| C: bir müşterinin siparişleri ve satır sayıları | 50 satır | **İki** seq scan üzerinde Parallel Hash Join | iki tablo da baştan sona | 186,9 ms |

**Sorgu B sayfa olarak:** `shared hit=4.472` + `shared read=16.362` = **20.834 sayfa ≈ 163 MB**; bu, `order_items` tablosunun boyutuyla birebir aynı. 3 satır döndürmek için bütün tablo okundu.

### Planlar ne söylüyor

- Üç sorgu da dokunduğu tabloların **her sayfasını** okuyor, çünkü filtreledikleri veya join yaptıkları kolonlarda (`customer_id`, `order_id`) indeks yok.
- İş, sonuçla değil **tabloyla** birlikte büyüyor: sorgu B 3 satır döndürüp 163 MB okuyor.
- Süreler tek bir çağrı için kabul edilebilir görünüyor. 3. bölüm birçok çağrıyı ölçüyor.

## 3. Düzeltmeden önce gecikme

[`sql/tr/08_measure_latency.sql`](../sql/tr/08_measure_latency.sql), ölçüm etiketi `before_index`: sorgu başına 200 çağrı, her biri farklı bir müşteri veya siparişle. `CALL` pgAdmin'de 45,5 sn sürdü. Ekran görüntüsü: [`04_latency_before.png`](04_latency_before.png)

| Sorgu | Çağrı | ort. (ms) | p50 (ms) | p95 (ms) | p99 (ms) | max (ms) | Dönen satır |
| ----- | ----- | --------- | -------- | -------- | -------- | -------- | ----------- |
| A: bir müşterinin son 10 siparişi | 200 | 41,15 | 40,12 | 48,68 | 60,94 | 70,16 | 2.000 (çağrı başına 10) |
| B: bir siparişin satırları | 200 | 73,47 | 72,73 | 83,80 | 99,06 | 115,92 | 500 (çağrı başına ortalama 2,5) |
| C: bir müşterinin siparişleri ve satır sayıları | 200 | 112,06 | 111,00 | 125,23 | 149,40 | 151,85 | 10.000 (çağrı başına 50) |

### Sayılar ne söylüyor

- **p50 ile p95 birbirine yakın:** p95, p50'nin yalnızca %13–21 üstünde (sorgu B: (83,80 − 72,73) / 72,73 ≈ %15). Neredeyse her çağrı aynı süreyi alıyor, çünkü her çağrı bütün tabloyu okuyor. Sorun birkaç şanssız çağrı değil, **her** çağrının yaptığı iş.
- **Ortalama ≈ p50:** Dağılım bu kadar düzgün olunca ortalama burada bir şey gizlemiyor. Süreler dengesiz olsaydı kuyruğu gizlerdi (ders 1).
- **Küçük kuyruk** (p99, max) sorgulardan değil ortamdan geliyor: makinedeki diğer işler, Docker Desktop, checkpointer gibi arka plan süreçleri. Bütün çağrılar aynı işi yapıyor; fazladan süre okuma değil, beklemedir.
- Dönen satır sayıları beklenen değerlerle uyuşuyor; yani her çağrı yapması gereken işi yaptı.
