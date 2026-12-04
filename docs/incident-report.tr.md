# Olay Raporu: Açık Bir Transaction'ın Beklettiği Sipariş Güncellemeleri

🇬🇧 [English](incident-report.md) | 🇹🇷 **Türkçe**

> **Laboratuvar notu:** Bu olay bir laboratuvarda, [`sql/tr/11_blocking_incident.sql`](../sql/tr/11_blocking_incident.sql) ile, kendi bilgisayarımdaki Docker Desktop'ta çalışan PostgreSQL 18 üzerinde bilerek oluşturuldu. Oturumların rollerini üç pgAdmin Query Tool sekmesi oynadı. Bütün veriler yapaydır. Rapor, gerçek bir olay sonrası değerlendirmenin biçimini izler.

## Özet

Bir oturum 424242 numaralı siparişi bir transaction içinde değiştirdi ve sonra `COMMIT` veya `ROLLBACK` yapmadan durdu. Satır kilidini üç dakikadan uzun süre tuttu. Aynı siparişi değiştirmek isteyen ikinci bir oturum bu süre boyunca bekledi. Bekleten oturum `pg_stat_activity`, `pg_blocking_pids()` ve `pg_locks` ile bulundu ve olay, açık transaction bitirilerek çözüldü. Sonunda hiçbir veri kaybolmadı veya değişmedi.

## Etki

| Öğe | Değer |
| --- | ----- |
| Etkilenen iş | 424242 numaralı siparişteki değişiklikler (`app.orders` tablosunun bir satırı) |
| Bekleyen oturum | 1 |
| En uzun bekleme | 3 dk 6 sn (teşhis anında) |
| Diğer siparişler | Etkilenmedi: satır kilidi yalnızca aynı satıra ihtiyaç duyan oturumları bekletir |
| Veri | Değişmedi: iki deneme değişikliği de geri alındı; sipariş ilk durumunu, `shipped`, korudu |

Gerçek bir mağazada bekleyen oturum o siparişi güncellemeye çalışan bir müşteri veya bir servis olurdu ve uygulamadaki bir zaman aşımına kadar takılı kalırdı.

## Zaman çizelgesi

Süreler, bekleten transaction'ın başlangıcına (T) göredir. Teşhis sorgularının `transaction_age` ve `waiting_for` kolonlarından alındı.

| Zaman | Olay |
| ----- | ---- |
| T | `tab1_blocker` oturumu (pid 9874) `BEGIN` ve `UPDATE app.orders SET status = 'paid' WHERE id = 424242` çalıştırıyor, sonra hiçbir şey yapmıyor. Durumu `idle in transaction` oluyor. |
| T + 8 sn | `tab2_waiter` oturumu (pid 9876) aynı siparişte `UPDATE ... SET status = 'cancelled'` çalıştırıyor. Komut bitmiyor. |
| T + 28 sn | `pg_stat_activity`: bekleten `idle in transaction`, bekleyen `active` ve `wait_event_type = Lock`. |
| T + 3 dk 14 sn | `pg_blocking_pids()`: 9876 numaralı pid'i 9874 numaralı pid bekletiyor; 3 dk 6 sn'dir bekliyor. |
| hemen ardından | `pg_locks`: bekleyen, bekletene ait 912 numaralı transaction üzerinde bir `ShareLock` bekliyor. |
| çözüm | Bekleten `ROLLBACK` çalıştırıyor. Bekleyen aynı anda bitiyor, sonra kendi deneme değişikliğini geri alıyor. `pg_blocking_pids()` satır döndürmüyor. |

## Kanıt

| Ekran görüntüsü | Ne gösteriyor |
| --------------- | ------------- |
| [`10_incident_activity.png`](../evidence/10_incident_activity.png) | `pg_stat_activity`: pid 9874 `idle in transaction` (`wait_event` `ClientRead`), pid 9876 `active` ve `Lock` / `transactionid` bekliyor |
| [`11_incident_blocking.png`](../evidence/11_incident_blocking.png) | `pg_blocking_pids()`: tek satır, bekleyen 9876 → bekleten 9874, bekleme 00:03:06, bekletenin transaction'ı 00:03:14'lük |
| [`12_incident_locks.png`](../evidence/12_incident_locks.png) | `pg_locks`: ilk satır bekleyen için `transactionid` 912, `ShareLock`, `granted = false`; bekleten 912 numaralı transaction üzerinde `ExclusiveLock` tutuyor |
| [`13_incident_terminated.png`](../evidence/13_incident_terminated.png) | Son çare yolu: `pg_terminate_backend`'den sonra bekletenin bağlantısı |
| [`14_lock_timeout.png`](../evidence/14_lock_timeout.png) | `lock_timeout = '5s'` ile bekleyen komut *canceling statement due to lock timeout* hatasıyla sonlanıyor |

## Kök neden

Bir transaction açıldı ve açık bırakıldı. Bir `UPDATE` satır kilidini transaction bitene kadar tutar; bu yüzden oturum hiçbir şey yapmazken kilidi tutmaya devam etti. Bekleyen oturumun bir süre sınırı yoktu; bu yüzden sonsuza kadar bekleyecekti.

**Neden kolayca görülmedi:** bekleten CPU kullanmıyordu ve hiçbir komut çalıştırmıyordu. `query` kolonu dakikalar önce bitmiş bir `UPDATE` gösteriyordu. Sorunu yalnızca durumu, `idle in transaction`, ve transaction'ının yaşı gösterdi.

## Çözüm

1. **Seçilen yol:** bekleten oturumun sahibi transaction'ı `ROLLBACK` ile bitirdi. Bekleyen hemen devam etti.
2. **Son çare, o da denendi:** sahibine ulaşılamadığında, bekleten pid üzerinde `pg_terminate_backend()` bağlantısını kapatır ve transaction'ını geri alır. Bekleyen hemen devam etti; bekletenin değişikliği kayboldu (sipariş `shipped` olarak kaldı). `pg_cancel_backend()` işe yaramazdı: yalnızca çalışan bir komutu durdurur, bekleten ise idle durumdaydı.

## Önlem

| Önlem | Etkisi |
| ----- | ------ |
| Uygulama rolleri için `idle_in_transaction_session_timeout` | Bir transaction'ı uzun süre açık ve boşta bırakan oturumu sonlandırır; kilit bir insana gerek kalmadan bırakılır |
| Uygulama rolleri için `lock_timeout` | Bir komut birkaç saniye bekledikten sonra vazgeçer ve takılı kalmak yerine uygulamanın ele alabileceği bir hata döndürür (denendi: 17. bölüm) |
| Uygulamada kısa transaction'lar | Bir transaction'ın içinde asla bir kullanıcıyı, bir ağ çağrısını veya bir dosyayı bekleme |
| İzleme | Bir oturum birkaç dakikadan uzun `idle in transaction` kaldığında veya `pg_blocking_pids()` birkaç saniyeden uzun satır döndürdüğünde uyarı ver |

**Sonraki iş, yapıldı:** sınırlar [`sql/tr/12_role_timeouts.sql`](../sql/tr/12_role_timeouts.sql) ile rol bazında ayarlandı (`app_user`: `lock_timeout` 3 sn, `statement_timeout` 5 sn, `idle_in_transaction_session_timeout` 1 dk; `report_user`: 30 sn ve 5 dk); böylece uygulamayı değiştirmeden o rolün her yeni bağlantısına uygulanıyorlar.

### Önlem, denendi

Her sınır `shop_perf`'e yeni bir `app_user` bağlantısıyla denendi. Ayarlarda `source = 'database user'` görünüyordu; yani oturumdan değil, rolden geliyorlardı.

| Test | Sınır olmadan (olay) | Sınırla |
| ---- | -------------------- | ------- |
| `SELECT pg_sleep(10)` | 10 sn çalışır | 5 sn sonra iptal: *canceling statement due to statement timeout* |
| Başka bir oturumun kilitlediği bir siparişte `UPDATE` | 3 dakikadan uzun bekledi | 3,03 sn sonra iptal: *canceling statement due to lock timeout* |
| `BEGIN; UPDATE ...` ve sonra hiçbir şey | bir insan müdahale edene kadar kilidi tuttu | 1 dakika sonra PostgreSQL oturumu sonlandırdı ve değişikliğini geri aldı; sipariş `shipped` olarak kaldı |

Sunucu log'u son testin sebebini kaydediyor:

```text
2026-12-04 23:20:24.341 UTC [14713] user=app_user db=shop_perf client=172.18.0.1 FATAL:  terminating connection due to idle-in-transaction timeout
```

pgAdmin yalnızca genel bir "bağlantı koptu" mesajı gösterdi; gerçek sebep log'da.

| Ekran görüntüsü | Ne gösteriyor |
| --------------- | ------------- |
| [`15_role_settings.png`](../evidence/15_role_settings.png) | `pg_db_role_setting`: `shop_perf`'te `app_user` ve `report_user` sınırları |
| [`16_app_user_settings.png`](../evidence/16_app_user_settings.png) | Yeni bir `app_user` bağlantısı: `source = 'database user'` ile üç değer |
| [`17_idle_timeout_watch.png`](../evidence/17_idle_timeout_watch.png) | `pg_stat_activity`: zaman aşımından önce `idle in transaction` durumundaki `app_user` oturumu |
| [`18_server_log_idle_timeout.png`](../evidence/18_server_log_idle_timeout.png) | Yukarıdaki sunucu log satırı |

**Test sırasında bir hata ve nasıl bulunduğu:** bağlantı koptuktan sonra pgAdmin test sekmesini `postgres` olarak yeniden bağladı; `postgres`'in bu sınırlardan hiçbiri yok, bu yüzden ilk boşta bekleme testi hiçbir şey yapmadı. `pg_stat_activity` üzerindeki izleme sorgusu (`usename = 'app_user'` filtresiyle) hiç satır döndürmedi ve sorunu gösterdi. Ders: bir testten önce `current_user`'ı kontrol et.

## Dersler

- Önce `idle in transaction` ara; bekleten genelde **hiçbir şey yapmayan** oturumdur.
- `pg_blocking_pids()` "kim kimi bekletiyor" sorusunu tek sorguda cevaplar; `pg_locks` kilidin kendisini açıklar.
- Bir oturumu sonlandırmadan önce sahibine sor. Sonlandırmak işini çöpe atar.
