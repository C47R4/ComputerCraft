# Drone projesinden çıkan dersler

Bu dosya kargo drone'unu (`drone.lua`, `pod.lua`) yaparken öğrendiklerimizin özeti.
Amaç: ileride başka bir uçan araç (helikopter, uçak, zeplin, başka tip drone) ya da
benzer parçaları (pervane, swivel, sensör, pod bilgisayarı) kullanan bir araç yaparken
aynı hataları tekrar yapmamak.

Kullanım kılavuzu `README.md`'de; burada sadece **neyi neden böyle yaptığımız** ve
**neyin işe yaramadığı** var. Commit geçmişi (`git log -- drone`) ayrıntılar için kaynak.

> Doğruluk notu: İlk sürümler sadece basit bir fizik simülasyonunda ve sahte CC ortamında
> denendi. Sonraki düzeltmelerin bir kısmı oyundan alınan **uçuş kaydına** (flightlog.csv)
> dayanıyor; bunlar aşağıda "(uçuş kaydı)" diye işaretli. İşaretsiz olanlar mantıkla
> çıkarıldı, oyunda ayrıca denenmeli.

---

## 1. Platform gerçekleri (Create Aeronautics + Avionics + CC:Tweaked)

Bunları bir daha deneyerek keşfetmek zorunda kalmayalım:

- **Avionics Controller'a modem değil, düz kablo değmeli.** Controller'a takılan wired modem
  ağı controller'a bağlamaz. Bilgisayarda wired modem, controller'da kablo. Peripheral adları
  `ship_...` diye gelir. Yerde (monte edilmemiş gemide) controller hiçbir şey bağlamaz.
- **Controller sadece kendi gövdesindeki blokları görür.** Swivel bearing üstündeki (dönen)
  alt-gemideki motorlar ana bilgisayara görünmez. Çözüm: o alt-gemiye küçük bir **pod
  bilgisayarı** + ender modem; ana bilgisayar komutu rednet ile yollar.
- **Konum: gemideki bilgisayarda normal GPS çalışıyor** (oyunda denendi). Başta gemideki
  bilgisayarın uzak bir "plot" koordinatında durduğunu ve GPS'in yanlış konum vereceğini
  varsaymıştık; bu yanlış çıktı. Kod hâlâ sırayla CC: Sable (`sublevel.getLogicalPose()`,
  konum + yön) → Astrocompass → GPS deniyor ve GPS'i irtifa sensörüyle karşılaştırıyor
  (8 bloktan fazla farkta reddediyor). Bu sıra zararsız ama gereksiz olabilir; yeni araçta
  doğrudan GPS ile başlanabilir. GPS **yön** vermez: yön için CC: Sable, navigation table
  ya da uçarken gidilen rota gerekir.
  - Ender modem kumanda ve pod'lar için yine öneriliyor (uzak mesafede menzil); "plot yüzünden
    menzil yetmez" gerekçesi GPS varsayımıyla aynı kaynaktan geliyor, ayrıca doğrulanmadı.
- **CC: Sable yönü quaternion nesnesi olarak verir** (`q.v = {x,y,z}`, `q.a = w`); düz tablo
  ya da dizi de gelebilir. `quatParts()` hepsini kabul ediyor, aynısını kullanın.
- **Gimbal sensörü:** `getGravity()` gövde ekseninde yerçekimi vektörü verir → burun/yatış
  bundan hesaplanır (`M.attitude`). `getAngularRates()` (gyro) da var ama **ekseni, işareti ve
  birimi belgeli değil**; uçarken açı farkıyla korelasyonu ölçülüp doğrulanınca kullanılıyor
  (`M.gyroCheck`). Yeni bir sensörde de "belgeye güvenme, ölçüp doğrula" yaklaşımı.
- **Altitude sensor:** `getHeight()`, `getVerticalSpeed()`. **Velocity sensor:** tek eksen,
  `getVelocity()`; işareti setup'ta öğrenilir (`velF.sign`). İleri ve yan için iki ayrı sensör.
- **Motorlar sadece tam sayı RPM alır.** Düşük hover RPM'inde 1 RPM büyük itki farkı demek →
  kesirli kısım biriktirilip sırayla yukarı/aşağı yuvarlanıyor (dithering). Pervanenin ataleti
  bunu yumuşatır. (uçuş kaydı)
- **Swivel açıları 0/360'ta sarar** → her açı farkında `wrap180` kullanın.
- **Swivel yoksa açı bilinmez**: motor RPM × süre × derece/RPM-sn ile tahmin ediliyor; zamanla
  kayar, `drone sifirla` ile elle düzeltme gerekiyor. Mümkünse hep swivel bearing (açı okunur) kullanın.
- **Create: New Age elektrik motorunun CC desteği yok.** Sabit hızda çalıştırıp arkasına
  `Create_RotationSpeedController` koyuyoruz, bilgisayar onun `setTargetSpeed`'ini sürüyor.
  Creative motor: `setGeneratedSpeed`. Kodda motor tipi → fonksiyon tablosu var (`MOTOR_TYPES`),
  yeni motor tipi oraya eklenir. Motorun SU kapasitesi yetmezse ağ overstress olur, araç düşer.
- **Propeller bearing'in itki yönü scroll ile ters çevrilebiliyor.** Bir köşe havayı yukarı
  iterse kalkışta o köşe çöker / takla atar. Setup'ta her pervane için sorulmalı.

## 2. Kontrol döngüsü zamanlaması (en pahalı ders)

- **Mod peripheral çağrılarının çoğu sunucunun ana thread'ini bekler: her çağrı ~1 tick (50 ms).**
  ~10 sensör sırayla okununca bir kontrol karesi ~0.5 sn sürüyordu; denge yarım saniye geç
  tepki verip drone **beşik gibi sallanıyordu**. (uçuş kaydı)
- **Çözüm:** tüm sensörleri `parallel.waitForAll` ile **aynı anda** oku, bir önceki karenin
  motor yazma komutlarını da aynı pakete koy. Sonuç: kare başına ~1 tick.
  Yeni her araçta **ilk iş** bu yapı olsun (`readSensors(extra)`).
- **Döngü süresini ekranda ve kayıtta göster** (`dongu ... ms`, `loopMs`). 50–100 ms normal;
  300+ ms ise bir şey sırayla okunuyor demek. Sallantıyı kazançla çözmeye çalışmadan önce buna bak.
- **Zaman için `os.clock()` (oyun tick'i) kullan**, gerçek saat değil: sunucu yavaşlayınca
  `dt` fiziğe göre doğru kalır. (Pod'da bağlantı zaman aşımı için `os.epoch` yeterli.)

## 3. Kontrol mimarisi dersleri

- **Kademeli kontrol:** irtifa hatası → dikey hız hedefi → RPM (PI). Yatay: hız hedefi →
  kanat eğimi. Her hedef **rampalı** değişir (`vAccel`, `accel`, `tiltRate`); ani adım = sallantı.
- **Kazançları gerçek hover RPM'ine oranla** (`sc = hoverEst / 100`). Dişli/yelken/kargo
  değişince sabit kazançlar ya zayıf (devrilir) ya güçlü (titrer) kalıyordu.
- **Sadece hız farkıyla eğilen kanat hedef hıza ulaşamaz** (30 hedefte 26'da takılıyordu,
  uçuş kaydı). Hızı korumak için gereken eğim (`dragK × hız`) ileri besleme olarak eklenmeli.
- **Pervanenin dünyaya göre eğimi = kanat eğimi + gövde eğimi.** Kaldırma kaybı telafisinde
  (`1/cos`) ikisini birlikte hesaba kat, yoksa seyirde irtifa düşer.
- **Gövdeyi düz tutup sadece kanatları eğmek** (kargo dökülmesin) mümkün ama kanat eğimi gövdeyi
  devirmeye çalışır. Gövde eğilince kanat yetkisini (`auth`) **anında** kesip geri açmak
  kendi kendine salınım yaptı. Doğrusu: süzülmüş eğime göre **hızlı kes, yavaş aç**. (uçuş kaydı)
- **Hepsi aynı yöne eğilen kanatlar yavaş** değişmeli (gövdeyi sallar), **dönüş için ters eğilen
  kanatlar hızlı** olabilir (tepkileri birbirini götürür; yavaş olursa dönüşü geç durdurup savrulur).
- **Dönüş hızı hedefi hatayla orantılı ve sınırlı olmalı**; hedefe yakınken açı hızla değişir,
  sakin dönülmeli. Hızla dönerken ileri hızı kıs. (Aksi: yerinde fırıl fırıl dönme.)
- **Hedefin üstünden geçtiysen geri dönmeye uğraşma, olduğun yere in** (hedef etrafında daire
  çizme sorunu). Son metrelerde hız mesafeyle orantılı düşsün.
- **Fren: "durabileceğin en son mesafe"** (`v² / 2a`) ile geç fren yap; yolda irtifa biraz düştü
  diye durup yeniden hızlanma (stop-and-go, uçuş kaydı).

## 4. Kalkış ve iniş

- **İlk uçuşta hover RPM bilinmez.** Pervaneleri yavaşça artır; drone yerden kesildiği anki RPM
  (komutla gerçek arasındaki gecikme düşülerek) hover kabul edilir ve hemen kaydedilir. Aksi
  halde fırlar ya da hiç kalkmaz.
- **Havadayken spin-up'ı asla yeniden başlatma** (bilgisayar yeniden açılırsa `st.spinUp=false`).
- **Kalkıştan önce iniş istenirse** pervaneleri yavaşça durdur, hover'a fırlatma.
- **Alçalırken pervaneler hiç durmasın** (`minLift`, `propFloor`): motor kapanıp açılınca
  drone düşüp sıçrıyordu.
- **Yamaçta/engebede kalkış:** yerdeyken denge kontrolcüsü zemine karşı gövdeyi düzeltmeye
  çalışırsa alçak taraftaki pervaneler hızlanır, drone yukarı kenarı üstünde döner, integral
  birikir, yerden kesilince karşı tarafa savrulup **ters döner**. Çözüm: yerdeyken hedef =
  kalkış anındaki eğim; yerden kesilince `liftLevelTime` içinde yavaşça düzleş. Yerde
  `tipAbort`'tan fazla devrilirse motorları **hemen** kes (yavaş durdurmak devrilmeyi tamamlıyordu).
- **Yerde mi havada mı?** `irtifa > yerdeki irtifa + 0.5` kalkışı bitirir. Basit ama işe yarıyor.

## 5. Uçarken öğrenen parametreler (dikkat!)

Öğrenen değerler (`hoverRPM`, `dragK`, `trimP/R`, `ffF/S`, gyro ölçeği) çok işe yarıyor ama:

- **Öğrenme ikinci bir integratör gibi davranır.** `ffF` (kanat eğimi → gövde torku) hızlı
  öğrenince (0.2) seyirde ±12° / 8 sn salınım yaptı; etkisi eğimin karesiyle büyüyor.
  0.02'ye düşürüldü. Kural: **öğrenme hızı, kontrol döngüsünden en az 10 kat yavaş.** (uçuş kaydı)
- **Sadece sakin anlarda öğren:** hız sabit, gövde düz, ivme ~0, yetki tam. Sallanırken öğrenilen
  değer sallanmayı büyütür.
- **Yanlış öğrenilmiş değeri temizleme yolu olsun** (`TUNE_VERSION` ile güncellemede sıfırlama,
  `drone ayar trimP 0`).
- Öğrenilenleri disk dolsa bile kaybetmeyecek şekilde yaz; yerdeyken kaydet.

## 6. Güvenlik ve hata toleransı

- **Ctrl+T uçarken programı öldürmemeli:** `os.pullEvent = os.pullEventRaw` (uçuş boyunca).
  Aksi halde drone havada kontrolsüz kalır.
- **Uçarken çalışma hatası → bırakma, logla ve döngüyü yeniden başlat** (`pcall` +
  `/drone.err`, boyut sınırlı).
- **Sensörleri zorunlu / isteğe bağlı diye ayır.** Nav table veya hız sensörü okunamazsa iniş
  yok, onlarsız devam. Gimbal/irtifa 3 sn okunamazsa: kanatlar düz, pervaneler hover'ın biraz
  altına, yumuşak alçalış.
- **Açısı okunamayan kanadın motorunu durdur** (eski açıyla sürülürse dönmeye devam eder).
- **Bilgisayar havada yeniden başlarsa** (chunk yüklemesi) durumdan (`/drone.state`) devam et:
  armed, mod, hedef, tahmini kanat açıları.
- **Pod bağlantısı koparsa:** 2 sn son hızda kal, sonra yavaşça (10 RPM/sn) yavaşla.
- **Acil durdurma çift basış** (1.5 sn içinde 2 kez K) olsun, tek tuş kazayla basılır.
- **Disk küçük (~1 MB):** her log/kayıt dosyasının boyut sınırı olsun; config yazımı `pcall` içinde.
- **Chunk yükleme** uzak yolculukta gerçek bir risk; bilgisayar durursa araç düşer.

## 7. Kurulum (setup) deneyimi

- **Önce tüm motorları 0 RPM'e çek:** yeni konan speed controller kendi varsayılan hızıyla döner.
- **Peripheral adından ne olduğunu tahmin etme, oyuncuya sor:** her motoru sırayla çalıştır,
  "ne oldu?" (pervane / kanat / başka) diye sor, köşeyi ve yönü sor.
- **Soru cevaplanana kadar motoru düzenli aralıklarla çalıştırmaya devam et** (kanat 1 sn ileri
  1 sn geri, pervane 3 sn dön 1.5 sn dur); oyuncunun bakmaya vakti olsun. Cevaptan sonra
  başladığı yere geri döndür.
- Montaj anındaki "ön" yönünü (F3 `Facing`) sor; gövde ekseni ona göre.
- Kumanda ID listesi (boşsa herkes kumanda eder).

## 8. Ayar ve güncelleme yönetimi

- Tüm sabitler `DEFAULTS` tablosunda, kaydedilmiş `cfg` üstüne biner.
- **`TUNE_VERSION`:** varsayılanlar değişince eski kayıtlı ayarlar yenilenir, öğrenilen değerler
  (`hoverRPM`, `yawSign`, `dragK`, trim) korunur. Hatalı öğrenilen değerler versiyonla sıfırlanabilir.
- `drone ayar [ad değer]` ile dosya düzenlemeden ayar. Oyun içinde ayar yapmak çok daha hızlı.

## 9. Ayar yapma süreci: uçuş kaydı olmadan tahmin etme

- **En verimli araç uçuş kaydıydı** (`L` tuşu, 10 Hz CSV): irtifa, eğimler, hızlar, her pervane
  RPM'i, kanat açıları, kontrolcü hedefleri, döngü süresi, öğrenilen değerler.
  "Sallanıyor" tarifinden değil, kayıttan bakılınca sebepler hemen çıktı (döngü süresi, `ffF`
  salınımı, yetki 0↔100 atlaması).
- Kayıt yeniden başlatmada aynı dosyaya devam etmeli, disk dolmadan durmalı.
- Yeni araçta: **kontrol kodundan önce kayıt + ekranda döngü süresi** yazılsın.
- Kontrol fonksiyonu (`M.control`) saf fonksiyon (sensör + durum → çıktı); bu sayede oyun
  dışında basit bir fizik simülasyonuyla test edilebildi. Bu ayrımı koruyun.

## 10. Belirti → sebep → çözüm (kronolojik özet)

| Belirti | Sebep | Çözüm |
|---|---|---|
| Kalkışta bir köşe çöküyor | O pervane havayı yukarı itiyor | Setup'ta itki yönünü sor / scroll ile çevir |
| Kalkışta fırlıyor ya da kalkmıyor | Hover RPM yanlış | Yavaş spin-up, kesildiği RPM'i hover say |
| İnerken düşüp sıçrıyor | Pervaneler duruyordu | `minLift`, `propFloor` |
| Kargo dökülüyor / gövde yatıyor | Gövdeyi yatırarak hareket | `levelBody`: sadece kanatlar eğilir |
| Yerinde fırıl fırıl dönüyor | Dönüş kontrolü çok sert, kanat eğimi yavaş | Hatayla orantılı sınırlı dönüş, hızlı diferansiyel eğim |
| Hedef etrafında daire çiziyor | Üstünden geçince geri dönmeye çalışıyor | Geçtiyse olduğu yere in, son metrelerde yavaşla |
| Seyirde dur-kalk | İrtifa düşünce yolculuk duruyordu | Yükselirken de ilerle |
| Düşük RPM'de titreme | Tam sayı RPM | Dithering |
| Beşik gibi sallanma (yavaş) | Sensörler sırayla okunuyor, ~0.5 sn gecikme | Paralel okuma, aynı tick'te yazma |
| Hedef hızın altında kalıyor | Sadece P ile hız kontrolü | Öğrenilen sürükleme ileri beslemesi |
| Seyirde ±12° salınım | `ffF` öğrenmesi çok hızlı, yetki ani kesilip açılıyor | Öğrenme 10× yavaş, yetki süzülmüş eğimle |
| Ctrl+T ile havada kapanıyor | `terminate` olayı | `pullEventRaw` |
| Yamaçta kalkarken ters dönüyor | Yerdeyken zemine karşı düzeltme | Yerde kalkış eğimini hedefle, sonra yavaş düzleş |
| Disk doldu | Sınırsız log | Boyut sınırı, `pcall` ile yazma |

## 11. Yeni bir uçan araç için kontrol listesi

1. Peripheral'lar gerçekten görünüyor mu? (kablo, controller, alt-gemi → pod)
2. Konum ve yön kaynağı ne? (konum için GPS yeterli; yön için ayrı kaynak gerekir)
3. `readSensors` paralel, motor yazma aynı tick'te; döngü süresi ekranda.
4. Uçuş kaydı ve `ayar` komutu **ilk sürümde** olsun.
5. `M.control` saf fonksiyon; simülasyonda dene.
6. Kazançları gerçek hover/itki değerine oranla; tüm hedefler rampalı.
7. Kalkış: yavaş spin-up + yerden kesilmeyi algıla + yerde eğimi düzeltmeye çalışma.
8. İniş: pervaneleri durdurmadan süzül.
9. Öğrenen parametreler yavaş, sadece sakin anda, sıfırlanabilir.
10. Güvenlik: pullEventRaw, hata logla-devam et, sensör kaybında yumuşak alçalış, durum kaydı,
    çift basışlı acil durdurma, disk sınırları.
11. Setup: önce her şeyi 0'a çek, her motoru çalıştırıp oyuncuya sor, cevaba kadar tekrarla.
12. İlk deneme açık alanda, alçakta, kayıt açıkken.

## 12. Açık kalanlar / doğrulanmamışlar

- Yamaçta kalkış düzeltmesi oyunda henüz doğrulanmadı.
- Swivel'sız kanat açısı tahmini zamanla kayıyor; daha iyi bir çözüm yok.
- Engel algılama yok; dağlık bölgede sadece yüksek uçarak (`travelAltMin`) kaçınılıyor.
- Gemideki bilgisayarın gerçekten bir "plot" alanında durup durmadığı (GPS çalıştığına göre
  büyük ihtimalle durmuyor); README'deki bu açıklama da gözden geçirilmeli.
- Gyro (`getAngularRates`) eksen/birim gerçekte ne, tam bilinmiyor; korelasyonla çalışıyor.
- Chunk yükleme sunucu tarafına bağlı; kod sadece yeniden başlamadan devam edebiliyor.
