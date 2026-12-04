# Ders Notları

🇬🇧 [English](LEARNING_NOTES.md) | 🇹🇷 **Türkçe**

Bu notlar projeyi bir derse dönüştürür. Her ders öğrenilecek konuları, gözden kaçması kolay püf noktalarını ve kendini kontrol etmek için birkaç soruyu içerir. Proje ilerledikçe yeni dersler eklenir.

**Nasıl çalışılır:** ana noktaları oku, bağlantılı SQL'i bir deneme veritabanında çalıştır, kontrol sorularını cevapları açmadan **önce** yanıtla ve bir hafta sonra tekrar yanıtla.

## İçindekiler

1. [Performansın temelleri: "yavaş" ne demek](#1-performansın-temelleri-yavaş-ne-demek)
2. [Gerçekçi büyüklükte test verisi](#2-gerçekçi-büyüklükte-test-verisi)

---

## 1. Performansın temelleri: "yavaş" ne demek

**Dosyalar:** [`sql/tr/02_database.sql`](../sql/tr/02_database.sql), [`sql/tr/03_schema.sql`](../sql/tr/03_schema.sql), [`sql/tr/04_privileges.sql`](../sql/tr/04_privileges.sql)

**Ana noktalar**

- **Gecikme (latency):** bir sorgunun ne kadar sürdüğü. **Verim (throughput):** saniyede kaç sorgunun bittiği. Tek başına 30 ms süren bir sorgu iyi görünür; saniyede 200 kez çağrılırsa sunucuyu sürekli meşgul eder.
- **Ortalama ile p95:** p95, çağrıların %95'inin altında kaldığı süredir. Ortalama yavaş çağrıları gizler; p95 şanssız kullanıcıların hissettiğini gösterir. p99 aynı fikrin %99 için olanıdır.
- p95 bir **performans** ölçüsüdür. RPO ve RTO (2. proje) **kurtarma** ölçüleridir. Karıştırma.
- **Sıralı tarama (sequential scan):** tablonun tamamını satır satır okur. **İndeks taraması (index scan):** eşleşen satırlara bir indeks üzerinden atlar; kitabın arkasındaki dizin gibi.
- PostgreSQL `PRIMARY KEY` ve `UNIQUE` kısıtı için otomatik indeks oluşturur, **ama `FOREIGN KEY` kolonu için oluşturmaz**. Bu projede `orders.customer_id` ve `order_items.order_id` bilerek indekssiz.
- **id** bir satırın benzersiz numarasıdır. **Sequence** (identity) bu numaraları dağıtır. **İndeks** ise aramayı hızlandıran ayrı bir yapıdır. Primary key id üzerinde benzersiz bir indeks oluşturur, ama id'nin kendisi indeks değildir.

**Püf noktaları**

- ⚠️ "Veritabanı yavaş" bir teşhis değildir. Sor: hangi sorgu, ne kadar yavaş (bir sayı), ne zamandan beri, neye göre?
- ⚠️ Yabancı anahtar, üst satırın var olduğunu kontrol eder. O kolona göre yapılan sorguları hızlandırmaz.
- ⚠️ `CREATE DATABASE` bir transaction bloğu içinde çalışamaz. Tek başına çalıştır.
- ⚠️ Bir dosyayı çalıştırmadan önce Query Tool sekmesindeki veritabanı adını kontrol et. `shop_perf` yerine `postgres`'te çalıştırılan bir dosya bütün şemayı ve veriyi orada oluşturur. Temizlemek için önce `current_database()`'i kontrol et, sonra yanlış veritabanında `DROP SCHEMA app CASCADE;` çalıştır.

<details>
<summary>Kendini kontrol et</summary>

1. Bir sorgu 100 kez çağrılıyor: 94'ü 5 ms, 6'sı 900 ms sürüyor. Sorunu hangisi daha iyi gösterir, ortalama mı p95 mi?
   → p95. Ortalama yaklaşık 59 ms'dir ve kabul edilebilir görünür; p95 ise 900 ms'dir, çünkü çağrıların %5'inden fazlası yavaştır.
2. `03_schema.sql`'den hemen sonra `app.orders` tablosunun hangi kolonlarında indeks var?
   → Yalnızca primary key üzerinden `id`. `customer_id`'de yok.
3. Bir ekip arkadaşı "`customer_id` yabancı anahtar, yani indeksli" diyor. Doğru mu?
   → Hayır. PostgreSQL primary key ve unique kısıtlarını otomatik indeksler, yabancı anahtar kolonlarını indekslemez.

</details>

---

## 2. Gerçekçi büyüklükte test verisi

**Dosya:** [`sql/tr/05_load_data.sql`](../sql/tr/05_load_data.sql)

**Ana noktalar**

- Küçük tablolar her zaman hızlıdır: 1.000 satır birkaç sayfaya sığar ve sıralı tarama neredeyse hiçbir şeye mal olmaz. Performans sorunları ancak gerçekçi büyüklükte görünür. Burada: 1.000.000 sipariş ve 2.500.000 satır, yaklaşık 316 MB.
- Veri **deterministiktir** (`random()` ve `now()` yok); her yeniden kurulum aynı satırları ve aynı sorgu sonuçlarını verir.
- Sipariş tutarları **`INSERT`'in içinde** hesaplanır. Sonradan yapılan bir `UPDATE` 1.000.000 satırı yeniden yazar ve geride 1.000.000 ölü satır (dead tuple) bırakırdı (1. proje, ders 9).
- Büyük bir yüklemeden sonra `VACUUM (ANALYZE)`, **planlayıcı istatistiklerini** (kaç satır, hangi değerler) yeniler ve ileride index-only scan'in ihtiyaç duyacağı **görünürlük haritasını** (visibility map) oluşturur.

**Püf noktaları**

- ⚠️ Taze istatistik olmadan planlayıcı satır sayılarını tahmin eder ve kötü bir plan seçebilir. Her büyük yüklemeden sonra `ANALYZE` çalıştır.
- ⚠️ `VACUUM` bir transaction bloğu içinde çalışamaz. pgAdmin çok komutlu bir çalıştırmayı tek transaction olarak gönderir; bu yüzden `VACUUM`'u tek başına çalıştır.
- ⚠️ Tutar formülü sipariş id'lerinin 1'den başladığını varsayar. Yalnızca yeni ve boş tablolarda çalışır.

<details>
<summary>Kendini kontrol et</summary>

1. Proje neden 1.000 yerine 1.000.000 sipariş yüklüyor?
   → Küçük bir tabloda tam tarama bile hızlıdır; eksik bir indeks görülemez ve ölçülemez.
2. Her satırda `UPDATE app.orders SET total_amount = ...` geride ne bırakırdı?
   → 1.000.000 ölü satır: PostgreSQL yeni bir satır sürümü yazar ve eskisini VACUUM'a kadar tutar.
3. Planlayıcı bir filtrenin kaç satır döndüreceğini neye bakarak tahmin eder?
   → `ANALYZE`'ın topladığı istatistiklere.

</details>
