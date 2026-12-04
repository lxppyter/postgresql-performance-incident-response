# Ders Notları

🇬🇧 [English](LEARNING_NOTES.md) | 🇹🇷 **Türkçe**

Bu notlar projeyi bir derse dönüştürür. Her ders öğrenilecek konuları, gözden kaçması kolay püf noktalarını ve kendini kontrol etmek için birkaç soruyu içerir. Proje ilerledikçe yeni dersler eklenir.

**Nasıl çalışılır:** ana noktaları oku, bağlantılı SQL'i bir deneme veritabanında çalıştır, kontrol sorularını cevapları açmadan **önce** yanıtla ve bir hafta sonra tekrar yanıtla.

## İçindekiler

1. [Performansın temelleri: "yavaş" ne demek](#1-performansın-temelleri-yavaş-ne-demek)
2. [Gerçekçi büyüklükte test verisi](#2-gerçekçi-büyüklükte-test-verisi)
3. [EXPLAIN ANALYZE ile sorgu planı okumak](#3-explain-analyze-ile-sorgu-planı-okumak)
4. [Gecikmeyi ölçmek: yüzdelikler](#4-gecikmeyi-ölçmek-yüzdelikler)
5. [pg_stat_statements ile yavaş sorguları bulmak](#5-pg_stat_statements-ile-yavaş-sorguları-bulmak)
6. [Uygulamayı durdurmadan indeksle düzeltmek](#6-uygulamayı-durdurmadan-indeksle-düzeltmek)
7. [Canlı bir olay: diğerlerini bekleten oturum](#7-canlı-bir-olay-diğerlerini-bekleten-oturum)
8. [Önlemek: rol bazında zaman sınırları](#8-önlemek-rol-bazında-zaman-sınırları)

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

---

## 3. EXPLAIN ANALYZE ile sorgu planı okumak

**Dosya:** [`sql/tr/06_explain_baseline.sql`](../sql/tr/06_explain_baseline.sql)

**Ana noktalar**

- `EXPLAIN`, planlayıcının seçtiği **planı** ve **tahminlerini** gösterir. `EXPLAIN ANALYZE` sorguyu **çalıştırır** ve gerçekte ne olduğunu ekler. `BUFFERS`, kaç tane 8 kB'lık sayfaya dokunulduğunu ekler.
- Plan bir ağaçtır. **En içteki düğümden dışarı doğru** oku: en çok girintili düğüm önce çalışır ve satırlarını yukarı verir.
- Her düğümde tahmindeki `(cost=...)` `rows=` değerini `(actual ...)` içindeki `rows=` ile karşılaştır. Büyük fark, istatistiklerin yanlış veya eksik olduğunu gösterir.
- **`Rows Removed by Filter`**: okunup atılan satırlar. Küçük bir sonucun yanında büyük bir sayı, eksik bir indeksin işaretidir.
- **Buffers:** `shared hit` = PostgreSQL'in belleğinde bulunan sayfalar, `shared read` = işletim sisteminden gelmek zorunda kalan sayfalar. İkisinin toplamı yapılan iştir. Bu projede toplamlar sabittir (`orders` için 8.475 sayfa); süreler ise çalıştırmadan çalıştırmaya değişir.
- **Paralel planlar:** `Gather`, birkaç işçinin (worker) satırlarını toplar. `loops=3` olduğunda `rows` ve `Rows Removed by Filter` **döngü başına ortalamadır**: toplam için 3 ile çarp.
- `cost` planlayıcının kendi birimindedir, milisaniye değildir. Planları karşılaştırmak için kullan, süre olarak okuma.

**Püf noktaları**

- ⚠️ `EXPLAIN ANALYZE` komutu gerçekten çalıştırır. `EXPLAIN ANALYZE DELETE ...` siler. Veri değiştiren komutları `BEGIN; ... ROLLBACK;` içine al.
- ⚠️ İlk çalıştırma daha yavaş olabilir, çünkü sayfalar henüz bellekte değildir. İki kez çalıştır ve ikincisini kaydet, ya da ikisini de hangisinin hangisi olduğunu belirterek kaydet.
- ⚠️ Çalışma süresi tek başına hiçbir şeyi açıklamaz. Sorgunun **neden** yavaş olduğunu Buffers ve `Rows Removed by Filter` gösterir.

<details>
<summary>Kendini kontrol et</summary>

1. Paralel bir seq scan `Rows Removed by Filter: 333317` ve `loops=3` gösteriyor. Toplamda yaklaşık kaç satır atıldı?
   → Yaklaşık 1.000.000 (333.317 × 3): eşleşen 50 satır dışında tablonun bütün satırları.
2. Bir plan 3 satır döndürmek için 20.834 sayfa okuyor. Bu kabaca ne kadar veri eder?
   → 20.834 × 8 kB ≈ 163 MB, yani `order_items` tablosunun tamamı.
3. `EXPLAIN ANALYZE DELETE FROM app.orders WHERE ...` neden tehlikelidir?
   → ANALYZE komutu çalıştırır; geri alınan bir transaction içinde değilse satırlar gerçekten silinir.

</details>

---

## 4. Gecikmeyi ölçmek: yüzdelikler

**Dosyalar:** [`sql/tr/07_latency_setup.sql`](../sql/tr/07_latency_setup.sql), [`sql/tr/08_measure_latency.sql`](../sql/tr/08_measure_latency.sql)

**Ana noktalar**

- Bir `EXPLAIN ANALYZE` **tek** bir çağrıdır. Gecikme hedefi ise **birçok** çağrıyla ilgilidir; bu yüzden birkaç yüz çağrı ölç ve dağılıma bak.
- **Yüzdelik = sıralı listedeki bir konum.** Bütün süreleri en hızlıdan en yavaşa sırala; p95, 100'lük listede 95. sıradaki değerdir.
  - **p50** (medyan): tipik bir çağrı.
  - **p95, p99**: yavaş kuyruk; şanssız kullanıcıların hissettiği.
  - **max** (p100): en yavaş tek çağrı. Görmek faydalıdır, ama tek bir aykırı değer onu oynatabilir.
- Her yüzdelik hesaplanabilir (p90, p97, p99,9). Pratikte ekipler **p50, p95 ve p99**'u izler ve "p95 100 ms'nin altında" gibi bir hedefte anlaşır.
- Yüksek bir yüzdelik yeterince çağrı ister. 100 çağrıda p99 bir iki değere dayanır; 200 çağrıda iki üç değere.
- `clock_timestamp()` her çağrıda gerçek saati verir. `now()` bütün transaction boyunca aynı kalır; bu yüzden tek bir transaction içindeki hiçbir şeyi ölçemez.
- Bunlar **sunucu tarafı** sürelerdir. Kullanıcı ayrıca ağı ve uygulamayı da bekler.

**Püf noktaları**

- ⚠️ Ortalamaya göre karar verme. Birkaç çok yavaş çağrı iyi görünen bir ortalamanın içinde saklanır.
- ⚠️ Ölçümleri yalnızca aynı şekilde yapıldılarsa karşılaştır: aynı sorgular, aynı çağrı sayısı, aynı parametreler, aynı makine.
- ⚠️ Her ölçümü etiketle (`before_index`, `after_index`). Etiketsiz bir sayı sonradan karşılaştırılamaz.

<details>
<summary>Kendini kontrol et</summary>

1. 200 çağrı en hızlıdan en yavaşa sıralandı. p95 kaçıncı sırada?
   → 190. sırada: 200'ün %95'i.
2. p50 30 ms, p99 35 ms. Bu çağrılar hakkında ne söyler?
   → Süreler çok dengeli: neredeyse her çağrı aynı süreyi alıyor. Bir sorun varsa, birkaç şanssız çağrıda değil, her çağrının yaptığı iştedir.
3. Bir procedure içindeki bir çağrıyı ölçmek için `now()` neden işe yaramaz?
   → Transaction'ın başlangıç saatini döndürür ve içindeki her çağrı için aynıdır. `clock_timestamp()` gerçek saati döndürür.

</details>

---

## 5. pg_stat_statements ile yavaş sorguları bulmak

**Dosyalar:** [`sql/tr/09_pg_stat_statements.sql`](../sql/tr/09_pg_stat_statements.sql), [`sql/tr/06_explain_baseline.sql`](../sql/tr/06_explain_baseline.sql) içindeki D sorgusu

**Ana noktalar**

- Gerçek bir olayda kimse sana yavaş sorguları getirip vermez. İlk bakılacak yer `pg_stat_statements`'tır: "sunucuya en çok zaman kaybettiren sorgular hangileri?" sorusunu cevaplar. `EXPLAIN ANALYZE` ikinci sıradadır ve "bu sorgu neden yavaş?" sorusunu cevaplar.
- Her **sorgu kalıbı** için bir satır tutar: değerler `$1`, `$2`, ... ile değiştirilir. Yani 200 farklı müşteri için yapılan 200 çağrı, `calls = 200` olan tek bir satırdır.
- Sunucuya en çok neyin maliyet çıkardığını bulmak için **`total_exec_time`**'a (çağrı × ortalama süre) göre sırala. Milyon kez çağrılan 1 ms'lik bir sorgu, günde bir kez çalışan 5 saniyelik bir rapordan daha pahalı olabilir.
- `shared_blks_hit + shared_blks_read` değerini `calls`'a bölmek **çağrı başına sayfayı** verir. Bu bir tablonun boyutuna yakınsa, her çağrı o tabloyu baştan sona okuyor demektir.
- Eklenti sunucu **başlarken** yüklenmelidir (`shared_preload_libraries`); bu yüzden açmak için bir kez yeniden başlatma gerekir. Sonra görünümü okumak istediğin her veritabanında `CREATE EXTENSION` çalıştırılır.
- `pg_stat_statements.track = 'all'`, fonksiyon ve procedure'lerin **içinde** çalışan komutları da sayar. Varsayılan değer `'top'` ile yalnızca `CALL` listelenirdi. `toplevel` kolonu ikisini ayırır.
- `pg_stat_statements_reset()` sayaçları sıfırdan başlatır. Bir ölçümden önce sıfırla; böylece eski komutlar karışmaz.

**Tuzaklar**

- ⚠️ `ALTER SYSTEM` tek bir veritabanını değil bütün sunucuyu değiştirir ve yeniden başlatmadan sonra da kalır (`postgresql.auto.conf`). Önce mevcut değeri kontrol et: `shared_preload_libraries`'i ayarlamak listeyi değiştirir; var olan bir kayıt kaybolur.
- ⚠️ Yeniden başlatma bütün bağlantıları kapatır. Ortak bir sunucuda bunu planla ve diğer kullanıcılara haber ver.
- ⚠️ `CALL` satırı, içindeki her komutun süresini içerir. Onu diğer satırlarla toplama; aynı süre iki kez sayılır.
- ⚠️ Sayaçlar son sıfırlamadan beri birikir. Sıfırlama zamanı bilinmeden "1.000 çağrı" bir anlam taşımaz: dakikada mı, ayda mı?

<details>
<summary>Kendini kontrol et</summary>

1. X sorgusu 2 ms sürüyor ve günde 50.000 kez çağrılıyor. Y raporu 30 sn sürüyor ve günde bir kez çalışıyor. Hangisi sunucuya daha çok zaman kaybettiriyor?
   → X: 50.000 × 2 ms = günde 100 sn; Y = 30 sn. Ortalama süreye göre değil, toplam süreye göre sırala.
2. `pg_stat_statements`'ı açmak neden yeniden başlatma gerektiriyor da `pg_stat_statements.track` gerektirmiyor?
   → Kütüphane sunucu başlarken yüklenmelidir (`shared_preload_libraries`). `track` ise zaten yüklenmiş kütüphanenin normal bir ayarıdır.
3. Bir sorgunun `pages_per_call` değeri 20.834. Bu projedeki tablo boyutlarıyla bu ne söyler?
   → Her çağrı `order_items` tablosunun tamamını (20.834 sayfa) okuyor: filtrelediği kolonun indeksi yok.

</details>

---

## 6. Uygulamayı durdurmadan indeksle düzeltmek

**Dosya:** [`sql/tr/10_create_indexes.sql`](../sql/tr/10_create_indexes.sql)

**Ana noktalar**

- **En pahalı sebepten başla.** `pg_stat_statements` C ve B sorgularını en üste koydu; ikisi de `order_items` tablosunu baştan sona okuyor, çünkü `order_items.order_id` kolonunun indeksi yok. Tek bir indeks ikisinin de en büyük parçasını düzeltir.
- **`CREATE INDEX CONCURRENTLY`**, indeks oluşturulurken uygulamanın yazmaya devam etmesine izin verir. Düz bir `CREATE INDEX`, bitene kadar tablodaki her `INSERT`, `UPDATE` ve `DELETE`'i durdurur.
- **Bileşik indeks** `(customer_id, created_at DESC)`: önce filtre kolonu, sonra sıralama kolonu. PostgreSQL müşteriyi bulur ve kayıtları zaten doğru sırada okur; sıralama gerekmez. Yalnızca `customer_id` ile filtreleyen bir sorgu da bunu kullanabilir; yalnızca `created_at` ile filtreleyen bir sorgu kullanamaz.
- **Kısmi indeks** `(created_at) WHERE status = 'pending'`: yalnızca bir tür sorgunun ihtiyaç duyduğu satırlar. Daha küçüktür (burada tam bir indeksin yaklaşık dörtte biri) ve güncel tutması daha ucuzdur.
- **Index-only scan:** İndeks sorgunun ihtiyaç duyduğu her kolonu içeriyorsa ve visibility map sayfaların herkese görünür olduğunu söylüyorsa, PostgreSQL tabloyu hiç okumaz (`Heap Fetches: 0`).
- **İndeks bedava değildir:** disk alanı kullanır ve her `INSERT`, `UPDATE` ve `DELETE` onu da güncellemek zorundadır. Her kolona değil, gerçek sorguların ihtiyaç duyduğu yerlere indeks ekle.
- **Aynı şekilde tekrar ölç:** aynı sorgular, aynı değerler, aynı çağrı sayısı, yeni bir etiket (`after_index`). Sonra önceki ve sonraki p95'i karşılaştır.

**Tuzaklar**

- ⚠️ `CREATE INDEX CONCURRENTLY` bir transaction bloğu içinde çalışamaz. pgAdmin'de tek başına çalıştır.
- ⚠️ `CONCURRENTLY` ile oluşturma başarısız olursa (örneğin iptal edilirse) geride **geçersiz** bir indeks kalır. Okumada kullanılmaz, ama her yazmada yine de güncellenir. `pg_index.indisvalid` değerine bak, sonra `DROP INDEX CONCURRENTLY` ile sil ve yeniden oluştur.
- ⚠️ Kısmi indeks yalnızca sorgunun `WHERE` koşulu onun koşulunu içerdiğinde kullanılır. `WHERE status = 'paid'`, `WHERE status = 'pending'` ile oluşturulmuş bir indeksi kullanamaz.
- ⚠️ İndeks ekledikten sonra Seq Scan görmek her zaman hata değildir. Bir tablonun satırlarının çoğuna ihtiyaç duyan bir rapor için tek bir sıralı okuma, bir indeks üzerinden bir milyon kez atlamaktan daha ucuzdur.

<details>
<summary>Kendini kontrol et</summary>

1. Bu projede neden ilk oluşturulacak indeks `order_items.order_id`?
   → `pg_stat_statements`, en pahalı iki sorgunun (C ve B) bir siparişin satırlarını bulmak için `order_items` tablosunu baştan sona okuduğunu gösteriyor. Tek bir indeks ikisinin de o kısmını düzeltir.
2. Bir sorgu yalnızca `created_at` ile filtreliyor. `(customer_id, created_at DESC)` indeksini kullanabilir mi?
   → Verimli biçimde kullanamaz. İndeks önce `customer_id`'ye göre sıralıdır; `created_at` yalnızca her müşterinin kendi içinde sıralıdır.
3. "En yüksek cirolu 10 müşteri" raporu indekslerden sonra hâlâ Seq Scan kullanıyor. Bu bir sorun mu?
   → Hayır. Her siparişin `total_amount` değerine ihtiyaç duyuyor; bu yüzden bütün tabloyu sırayla okumak en ucuz yol.

</details>

---

## 7. Canlı bir olay: diğerlerini bekleten oturum

**Dosya:** [`sql/tr/11_blocking_incident.sql`](../sql/tr/11_blocking_incident.sql)

**Ana noktalar**

- **Satır kilidi transaction bitene kadar sürer.** Bir `UPDATE` değiştirdiği satırları kilitler. Kilit `UPDATE` bitince değil, ancak `COMMIT` veya `ROLLBACK` ile bırakılır.
- **Klasik bekleten hiçbir şey yapmaz.** `pg_stat_activity`'deki durumu `idle in transaction`: bir transaction açık ama hiçbir komut çalışmıyor. CPU kullanmadığı için meşgul görünmez, ama onun satırlarına ihtiyaç duyan herkes bekler.
- **Üç görünüm, üç soru:**
  - `pg_stat_activity`: her oturum ne yapıyor? (`state`, `wait_event_type`, transaction yaşı)
  - `pg_blocking_pids(pid)`: bu oturumu kim bekletiyor?
  - `pg_locks`: hangi kilitler tutuluyor (`granted = true`), hangileri bekleniyor (`granted = false`)?
- **Bekleyen bir `UPDATE` bir satırı değil, bir transaction'ı bekler.** `pg_locks`'ta bekletenin transaction numarası üzerinde `locktype = transactionid`, `mode = ShareLock`, `granted = false` olarak görünür.
- **Sırayla çöz:**
  1. bekleten oturumun sahibini bul ve `COMMIT` veya `ROLLBACK` yapmasını iste,
  2. yalnızca bu mümkün değilse: `pg_terminate_backend(pid)`. Bağlantıyı kapatır ve bitmemiş işini geri alır.
- **`lock_timeout`**, bir komutun kilidi çok uzun bekledikten sonra sonsuza kadar beklemek yerine vazgeçmesini sağlar. Uygulama ele alabileceği bir hata alır.

**Tuzaklar**

- ⚠️ Idle bir oturumun `query` kolonu, çoktan bitmiş olan **son** komutunu gösterir. Bu, transaction'ın ne yaptığına dair bir ipucudur; şu anda ne yaptığını göstermez.
- ⚠️ `pg_cancel_backend`, `idle in transaction` durumundaki bir bekletene karşı işe yaramaz: yalnızca çalışan bir komutu durdurur. Bekleten hiçbir şey çalıştırmıyor.
- ⚠️ `pg_terminate_backend`'den önce pid'i iki kez kontrol et. Yanlış oturumu ya da önemli bir işin ortasındaki bir oturumu sonlandırmak olayı büyütür.
- ⚠️ Bekletme (blocking) deadlock değildir. Bekletmede bir oturum, her an bitebilecek başka bir oturumu bekler. Deadlock'ta iki oturum birbirini bekler, bu yüzden hiçbiri bitemez; PostgreSQL bunu `deadlock_timeout` süresi dolunca (varsayılan 1 saniye) fark eder ve birini hatayla iptal eder.

<details>
<summary>Kendini kontrol et</summary>

1. `pg_stat_activity` 40 dakikadır `idle in transaction` durumunda olan bir oturum gösteriyor. Hiçbir şey yapmıyorsa neden sorun?
   → Açık transaction'ı değiştirdiği her şeyin kilidini hâlâ tutuyor. O satırlara ihtiyaç duyan her oturum bekliyor. Ayrıca eski satır sürümlerinin `VACUUM` ile temizlenmesini engelliyor.
2. "104 numaralı oturumu kim bekletiyor?" sorusunu hangi fonksiyon cevaplar?
   → `pg_blocking_pids(104)`.
3. Sahibinin `ROLLBACK` yapması neden `pg_terminate_backend`'den daha iyi?
   → Sahibi işin kaydedilmesi mi, atılması mı gerektiğini bilir. Sonlandırmak işi her zaman atar ve bağlantıyı kapatır; uygulama bunu beklemiyor olabilir.
4. Bekletme ile deadlock arasındaki fark ne?
   → Bekletme: biri diğerini bekler ve diğeri bitince sona erer. Deadlock: ikisi birbirini bekler; kendiliğinden bitmez, bu yüzden PostgreSQL birini iptal eder.

</details>

---

## 8. Önlemek: rol bazında zaman sınırları

**Dosya:** [`sql/tr/12_role_timeouts.sql`](../sql/tr/12_role_timeouts.sql)

**Ana noktalar**

- **Üç sınır, üç farklı soru:**
  - `lock_timeout`: tek bir komut bir **kilidi** ne kadar **bekleyebilir**?
  - `statement_timeout`: tek bir komut toplamda ne kadar **çalışabilir**?
  - `idle_in_transaction_session_timeout`: bir oturum **açık bir transaction'la** ne kadar **boşta kalabilir**? Sonra oturum sonlandırılır ve transaction'ı geri alınır; bu da kilitlerini bırakır.
- **`ALTER ROLE ... IN DATABASE ... SET`**, bir rol için bir veritabanında varsayılan bir değer saklar. O rolün her yeni girişi bunu alır; uygulamada değişiklik gerekmez. Diğer veritabanları etkilenmez.
- **Farklı roller, farklı sınırlar.** Uygulama (`app_user`) kısa komutlar çalıştırır ve asla takılı kalmamalı; bu yüzden sınırları saniyelerle ölçülür. Raporlar (`report_user`) daha uzun sürebilir; bu yüzden `statement_timeout` değerleri daha büyüktür.
- **`lock_timeout`, `statement_timeout`'tan kısa**; böylece bir kilit beklemesi kendi, daha anlaşılır hatasıyla biter: *statement timeout* değil, *lock timeout*.
- **Değerin nereden geldiğini kontrol et:** `pg_settings.source = 'database user'`, değerin `ALTER ROLE ... IN DATABASE`'den geldiği anlamına gelir. Saklanan ayarlar `pg_db_role_setting` içindedir.

**Tuzaklar**

- ⚠️ Ayarlar **giriş sırasında** okunur. Önceden açık olan bağlantılar eski değerlerini korur; `SET ROLE app_user` da onları yüklemez. Yeni bir bağlantıyla dene.
- ⚠️ Bir testten önce **kim** olduğunu kontrol et: `SELECT current_user;`. Bu laboratuvarda bağlantı koptuktan sonra pgAdmin sekme 2'yi `postgres` olarak yeniden bağladı; `postgres`'in bu sınırlardan hiçbiri yok ve boşta bekleme testi sessizce hiçbir şey yapmadı. Hatayı `pg_stat_activity` izleme sorgusu (`usename = 'app_user'` filtresiyle) hiç satır döndürmeyerek gösterdi.
- ⚠️ PostgreSQL bir oturumu sonlandırdığında istemci yalnızca genel bir "bağlantı koptu" mesajı gösterebilir. Gerçek sebep (`terminating connection due to idle-in-transaction timeout`) **sunucu log'unda** yazar.
- ⚠️ Bunlar güvenlik kontrolü değil, varsayılan değerlerdir: bir oturum onları `SET statement_timeout = 0` ile değiştirebilir. Hatalara karşı korurlar, onları aşmak isteyen birine karşı değil.
- ⚠️ `statement_timeout`'u düşünmeden bütün sunucuya (`ALTER SYSTEM`) koyma: bu sınıra sahip bir rolün çalıştırdığı `VACUUM`, `CREATE INDEX` veya yedekleme gibi bakım işleri de iptal edilir.
- ⚠️ Çok kısa bir sınır, yavaş anları hataya çevirir. Değerleri ölçülen gecikmeye göre seç (burada düzeltmeden sonra p95 5 ms'nin çok altında, yani 5 sn çok geniş bir pay bırakıyor) ve uygulamanın hatayı tekrar denemesini veya bildirmesini sağla.

<details>
<summary>Kendini kontrol et</summary>

1. Bir oturum `BEGIN; UPDATE ...` çalıştırdı ve sonra 10 dakika hiçbir şey yapmadı. Hangi ayar onu sonlandırır ve değişikliğine ne olur?
   → `idle_in_transaction_session_timeout`. Oturum sonlandırılır ve transaction'ı geri alınır; değişiklik kaybolur ve kilit bırakılır.
2. `lock_timeout` neden hiçbir kilit beklemeyen yavaş bir sorguyu, örneğin büyük bir raporu, durdurmaz?
   → Yalnızca **bir kilidi beklerken** geçen süreyi sınırlar. Çok uzun çalışan bir komutu `statement_timeout` sınırlar.
3. `ALTER ROLE app_user IN DATABASE shop_perf SET lock_timeout = '3s'` çalıştırdın, sonra açık olan `app_user` bağlantında `SHOW lock_timeout` ile kontrol ettin. 0 gösteriyor. Neden?
   → Ayar giriş sırasında okunur. Yeni bir bağlantı aç.

</details>
