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

[`sql/tr/06_explain_baseline.sql`](../sql/tr/06_explain_baseline.sql), her sorgunun ikinci çalıştırması. Ekran görüntüleri: [`03_explain_orders_by_customer.png`](03_explain_orders_by_customer.png), [`03_explain_items_by_order.png`](03_explain_items_by_order.png), [`03_explain_join_1.png`](03_explain_join_1.png), [`03_explain_join_2.png`](03_explain_join_2.png), [`03_explain_pending_orders.png`](03_explain_pending_orders.png)

| Sorgu | Dönen | Plan | Okunup atılan satır | Çalışma süresi |
| ----- | ----- | ---- | ------------------- | -------------- |
| A: bir müşterinin son 10 siparişi | 10 satır | `orders` üzerinde Parallel Seq Scan (3 süreç) | süreç başına 333.317 × 3 ≈ 1.000.000 | 34,8 ms |
| B: bir siparişin satırları | 3 satır | `order_items` üzerinde Parallel Seq Scan | 3'ü dışında 2.500.000 satırın hepsi | 76,1 ms |
| C: bir müşterinin siparişleri ve satır sayıları | 50 satır | **İki** seq scan üzerinde Parallel Hash Join | iki tablo da baştan sona | 186,9 ms |
| D: bir tarihten önceki en yeni 20 bekleyen sipariş | 20 satır | `orders` üzerinde Parallel Seq Scan, ardından top-N heapsort | yaklaşık 814.000 (bekleyen olmayan veya fazla yeni olan her sipariş) | 71,1 ms |

**Sorgu B sayfa olarak:** `shared hit=4.472` + `shared read=16.362` = **20.834 sayfa ≈ 163 MB**; bu, `order_items` tablosunun boyutuyla birebir aynı. 3 satır döndürmek için bütün tablo okundu.

**Sorgu D sayfa olarak:** `shared hit=6.609` + `shared read=1.942` = 8.551 sayfa. Tarama düğümünün kendisi 8.475 sayfa okuyor, yani `orders` tablosunun boyutu kadar; geri kalanı paralel yardımcı süreçlerin okuduğu küçük sistem sayfaları. `top-N heapsort` yalnızca en iyi 20 satırı 27 kB bellekte tutar, ama onları bulmak için her siparişe bakılır.

### Planlar ne söylüyor

- Dört sorgu da dokunduğu tabloların **her sayfasını** okuyor, çünkü filtreledikleri veya join yaptıkları kolonlarda (`customer_id`, `order_id`, `created_at` ile birlikte `status`) indeks yok.
- İş, sonuçla değil **tabloyla** birlikte büyüyor: sorgu B 3 satır döndürüp 163 MB okuyor.
- Süreler tek bir çağrı için kabul edilebilir görünüyor. 3. bölüm birçok çağrıyı ölçüyor.

## 3. Düzeltmeden önce gecikme

[`sql/tr/08_measure_latency.sql`](../sql/tr/08_measure_latency.sql), ölçüm etiketi `before_index`: sorgu başına 200 çağrı, her biri farklı bir müşteri, sipariş veya tarihle. Bu ölçüm sırasında `pg_stat_statements` açıktı (4. bölüm). Ekran görüntüsü: [`04_latency_before.png`](04_latency_before.png)

| Sorgu | Çağrı | ort. (ms) | p50 (ms) | p95 (ms) | p99 (ms) | max (ms) | Dönen satır |
| ----- | ----- | --------- | -------- | -------- | -------- | -------- | ----------- |
| A: bir müşterinin son 10 siparişi | 200 | 27,13 | 26,78 | 31,73 | 36,42 | 46,23 | 2.000 (çağrı başına 10) |
| B: bir siparişin satırları | 200 | 63,41 | 62,72 | 70,51 | 87,52 | 128,30 | 500 (çağrı başına ortalama 2,5) |
| C: bir müşterinin siparişleri ve satır sayıları | 200 | 102,95 | 102,78 | 115,15 | 129,03 | 142,29 | 10.000 (çağrı başına 50) |
| D: bir tarihten önceki en yeni 20 bekleyen sipariş | 200 | 45,16 | 43,46 | 61,80 | 65,27 | 68,35 | 4.000 (çağrı başına 20) |

### Sayılar ne söylüyor

- **A, B ve C'de p50 ile p95 birbirine yakın:** p95, p50'nin yalnızca %12–19 üstünde (sorgu B: (70,51 − 62,72) / 62,72 ≈ %12). Neredeyse her çağrı aynı süreyi alıyor, çünkü her çağrı bütün tabloyu okuyor. Sorun birkaç şanssız çağrı değil, **her** çağrının yaptığı iş.
- **Sorgu D'nin dağılımı daha geniş** (p95, p50'nin %42 üstünde). Her çağrı yine bütün tabloyu okuyor, ama tarih çağrıdan çağrıya değiştiği için filtreden geçip sıralamaya giren sipariş sayısı da değişiyor. Bazı çağrıların biraz daha fazla iş yapmasının sebebi büyük olasılıkla bu.
- A, B ve C'deki **küçük kuyruk** (p99, max) sorgulardan değil ortamdan geliyor: makinedeki diğer işler, Docker Desktop, checkpointer gibi arka plan süreçleri.
- Dönen satır sayıları beklenen değerlerle uyuşuyor; yani her çağrı yapması gereken işi yaptı.
- **Aynı makinedeki ölçümler de birbirinden farklı çıkar.** D sorgusu eklenmeden önce yalnızca A, B ve C ile yapılan ilk ölçüm, aynı iş için bundan %9–52 daha yavaştı. Bu ölçüm onun yerini aldı. Düzeltme sonrası ölçüm bunun hemen ardından, aynı koşullarda yapılıyor.

## 4. Sebebi pg_stat_statements ile bulmak

[`sql/tr/09_pg_stat_statements.sql`](../sql/tr/09_pg_stat_statements.sql), sayaçlar sıfırlandıktan ve 3. bölümdeki ölçüm yapıldıktan sonra. Ekran görüntüsü: [`05_pg_stat_statements.png`](05_pg_stat_statements.png)

Ölçüm procedure'ünün içinde çalışan komutlar (`toplevel = false`), toplam süreye göre sıralı:

| Sıra | Sorgu | Çağrı | Çağrı başına sayfa | Baştan sona okunan tablo |
| ---- | ----- | ----- | ------------------ | ------------------------ |
| 1 | C: bir müşterinin siparişleri ve satır sayıları | 200 | 29.325 | ikisi de: `orders` 8.475 + `order_items` 20.834 |
| 2 | B: bir siparişin satırları | 200 | 20.834 | `order_items` |
| 3 | D: bir tarihten önceki en yeni 20 bekleyen sipariş | 200 | 8.551 | `orders` |
| 4 | A: bir müşterinin son 10 siparişi | 200 | 8.475 | `orders` |

Procedure'ün `CALL`'u, içindeki her şeyin süresiyle birlikte bunların üstünde listelenir; bu yüzden bu satırlarla toplanmaz. Ölçüm aracının `INSERT` ve `DELETE` komutları neredeyse hiç zaman harcamıyor.

### Liste ne söylüyor

- Tek bir plan açmadan, liste her uygulama sorgusunun **her çağrıda** en az bir tabloyu baştan sona okuduğunu gösteriyor: çağrı başına sayfa sayıları tablo boyutlarıyla örtüşüyor.
- En pahalı iki sorgu, C ve B, aynı sebebi paylaşıyor: **`order_items.order_id` kolonunda indeks yok.** Tek bir indeks ikisinin de en büyük parçasını düzeltir. İlk düzeltme bu.
