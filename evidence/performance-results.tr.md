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
