# Hivemind Miner Sistemi (CC:Tweaked)

Merkezi bir kontrolcünün yönettiği, sürü halinde maden kazan turtle sistemi.

- **Kontrolcü bilgisayar**: sürülerin beyni. Her adımı hesaplar, damarlara kol gönderir, haritayı tutar.
- **Kontrol paneli (monitör)**: sürü sekmeleri, komut düğmeleri, üye durumu ve keşfedilen haritanın canlı görünümü.
- **Kademeli birimler**: turtle → grup → sürü (aşağıda).

## Kademeler

| Kademe | İçerik | Kural | Davranış |
|---|---|---|---|
| **Solo** | 1 miner | tam 1 miner | Tek başına 1 blok genişliğinde tünel kazar, iki yanını da tarar, gördüğü damarı kendisi kazıp rotasına döner |
| **Grup** | en fazla 7 miner + 3 loader | en az 1 miner (lider) + 1 loader (M) | Aşağıdaki üçgen formasyon |
| **Sürü** | birden fazla grup | en az 2 grup | Gruplar aynı rotada **üst üste katmanlar** halinde (`layerGap` blok arayla) birlikte ilerler |

Sürüde hiçbir grup diğerlerinden `maxLag` adımdan fazla öne geçmez. Bir grup eve dönerse (envanter dolu,
yakıt az, rota bitti) bütün sürü geri çağrılır; bir grup durursa bütün sürü duraklar.
`layerGap=3` iken her grup kendi y-1..y+1 bandını taradığı için katmanlar boşluksuz birleşir:

```
 yan görünüm (rota sağa doğru)
   grup 3  y+6  ==@==>
   grup 2  y+3  ==@==>
   grup 1  y    ==@==>
```

## Grup formasyonu

Rota yönüne göre (yukarısı = ilerleme yönü):

```
            [@]             @  = lider
       [<]  [M]  [>]        M  = ana loader (liderin arkasında, asla ayrılmaz)
    [<]     [s]     [>]     s  = yedek loaderlar (S1, S2)
 [<]        [s]        [>]  <> = sol (L1-L3) ve sağ (R1-R3) kollar
```

Grup ilerlerken 7 blok genişliğinde kesintisiz bir koridor kazar (`spread=1`). Loaderlar kazamadığı
için bu koridor ve kazılan damar tünelleri üzerinden A* ile hareket eder.

Eksik slotlar boş kalabilir (ör. 2 miner + 1 loader'lık küçük grup); lider ve M zorunludur.

## Karakollar

Karakol, ekiplerin döndüğü, park ettiği ve hizmet (boşaltma + yakıt) aldığı yerdir. Tek bir dock yerine
**çizgilerden** oluşur. Birimler (solo/grup/sürü) bir karakola bağlanır:

| Olay | Davranış |
|---|---|
| `RECALL` | Birim karakola döner, malzemeyi bırakır, yakıt alır ve **park eder** |
| Envanter doldu / yakıt azaldı | Karakola döner, hizmet alır ve **kaldığı yerden otomatik devam eder** (sürüde tüm gruplar birlikte) |
| Rota bitti | Karakola döner, hizmet alır ve park eder |
| Karakol bağlı değil | Eski davranış: rota başına döner |

### Çizgiler

Her çizginin bir **başlangıç bloğu**, bir **yönü** (north/east/south/west) ve bir **max uzunluğu** vardır;
başlangıçtan o yöne uzanır. Aynı türden istediğiniz kadar çizgi olabilir.

| Çizgi | Ne işe yarar | Kural |
|---|---|---|
| **yol** (`road`) | Turtle'ların karakolda yürüdüğü hücreler | Her yere konabilir. Birbirine bitişik/kesişen yollar tek bir yol ağı olur |
| **park** (`park`) | Turtle'ların beklediği yerler | Bir yol çizgisine **bitişik** olmalı. Yola değen her hücresi bir park yeridir |
| **servis** (`service`) | Yakıt alma / malzeme boşaltma noktalarının durduğu hücreler | Bir yol çizgisine **bitişik** olmalı. Hizmet, üzerindeki noktalardan yapılır |

- **Bitişik**: hücrelerden en az biri bir yol hücresine yandan, üstten ya da alttan değer. Sadece yola değen hücreler
  kullanılır; park/servis çizgisini yola **paralel** koyarsanız her hücresi kullanılır (yola dik koyarsanız sadece
  yola değen ilk hücresi).
- **Giriş**: giriş olarak seçilen yol çizgisinin başlangıç bloğu (varsayılan: ilk eklenen yol). Eski dock'un yerini
  alır: karakola gelen turtle'lar girişten yol ağına çıkar, giderken girişten iner. Giriş yoluna bağlı olmayan yollar
  ve onlara bitişik park/servis hücreleri kullanılmaz (`lines` uyarır).
- Çizgiler birbiriyle çakışamaz (aynı hücre iki çizgide olamaz).
- Turtle'lar karakolda sadece yol ağında yürür: park yeri → yol → servis noktası → yol → park yeri. Yol ağı sadece
  yürürken kilitlenir; farklı noktalarda aynı anda hizmet alınır.
- Park yerleri karakola bağlı ekiplere ada göre sırayla dağıtılır; her ekip üye sayısı kadar yer alır (çizgi no,
  sonra hücre sırasıyla). Yer yetmezse ekip dönüşte `park yeri yetersiz` ile durur: park çizgisi ekleyin ya da uzatın.
- Yol, park ve noktalar haritada bilinen boşluk değilse grubun lideri (loader'lar kazamaz) bunları ilk gelişte açar;
  miner'lar gerekirse yürürken kazar. Karakolu açık havada kurarsanız kazı gerekmez.
  - Miner'lar `outpostMinerFuel` (5000) yakıta kadar yakar, yanında 16 kömür taşır.
  - Loader'lar `outpostLoaderFuel` (5000) yakıta kadar yakar, yanında 64 kömür taşır (zincirdeki aktarım için).

```
 üstten görünüm (örnek, yön east)
                     [=][P]        kol yol (north) + yanında ikinci park çizgisi
        [B][Y][ ]    [=][P]        servis çizgisi (B: boşaltma, Y: yakıt noktası)
   [G][=][=][=][=][=][=][=][=]     giriş yolu (G: giriş = başlangıç bloğu)
        [P][P][P][P][P]            park çizgisi (yolun sağında, paralel)
```

### Karakol sunucusu (önerilen)

Karakola bir bilgisayar koyup `station.lua` çalıştırırsan karakol bir sunucu olur:
- Çizgileri ve noktaları sen atarsın. **Yakıt noktası** (turtle üstündeki/altındaki sandıktan kömür çeker) ve
  **boşaltma noktası** (turtle sandığa bırakır) bir **servis çizgisinin** hücresinde olmalı. Birden fazla olabilir;
  turtle'lar farklı noktalarda **aynı anda** hizmet alır.
- Sunucunun tek işi: boşaltma sandıklarındaki her eşyaya bakar; **yakıtsa yakıt noktalarının sandığına**,
  değilse **genel depoya** taşır. Temizlik/ayıklama yapmaz (genel depoyu sonradan kendi sistemin, ör. trenle toplar).
- Bir noktaya atanmamış her sandık **genel depodur**. Sandık yerine Create **item vault** da olur
  (karışık da kullanılabilir); her vault'a **tek** kablolu modem takın, iki modem aynı vault'u iki depo gösterir.
  Turtle'lar sandık, varil, vault, shulker ve ComputerCraft bloklarını (bilgisayar, modem, kablo) asla kazmaz.
- Yakıt stoğu ve depo doluluğu kontrolcüye bildirilir (panel `MENU > KARAKOLLAR`, terminal `outposts`).
  Yakıt noktası boşsa ya da genel depo doluysa uyarı düşer; turtle'lar stoğu olan yakıt noktasını tercih eder.

**Donanım:** bilgisayar + kablosuz/ender modem (kontrolcü için) + kablolu modem ağı (tüm sandıklar bu ağa bağlı).
Karakolun chunk'ı yüklü olmalı.

**Kurulum** (karakol bilgisayarında):
```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hivemind/install.lua station
```
```
name base                                  -- karakol adı (kontrolcüde bu adla görünür)
line add road    20 60 2 east 16           -- giriş yolu (ilk yol = giriş)
line add park    21 60 3 east 10           -- yolun sağında 10 park yeri
line add road    30 60 1 north 4           -- giriş yoluna bitişik kol yol
line add park    31 60 1 north 4           -- kol yolun yanında 4 park yeri
line add service 21 60 1 east 3            -- yolun solunda servis çizgisi
chests                                     -- kablolu ağdaki sandıklar (numaralı) ve rolleri
point add deposit 21 60 1 down 1           -- turtle (21,60,1)'de durur, altındaki 1 numaralı sandığa bırakır
point add fuel    22 60 1 up   2           -- turtle (22,60,1)'de durur, üstündeki 2 numaralı sandıktan yakıt çeker
lines                                      -- çizgiler, park yeri ve nokta sayıları, uyarılar
line len <id> <n> / line del <id> / entry <id>   -- uzunluk değiştir, sil, giriş yolunu seç
points / point del <id> / status
floor on|off                               -- girişin altı zemin (varsayılan on, aşağıya bakın)
```
- Sunucu geçersiz çizgiyi/noktayı reddeder: ilk çizgi yol olmalı; park/servis çizgisi bir yola bitişik olmalı;
  çizgiler çakışamaz; nokta bir servis çizgisinin girişe bağlı bir yola bitişik hücresinde olmalı. Bir çizgiyi
  silmek/kısaltmak bir noktayı ya da başka bir çizginin bağlantısını koparacaksa reddedilir.
- Uzunluk 1..64. Sandık numara (`chests` listesindeki sıra) ya da adıyla (`minecraft:chest_1`) verilebilir. Numara,
  kablolu ağa sandık eklenince/çıkarılınca değişebilir; nokta eklemeden hemen önce `chests` ile bakın.
- Konsolda yazamadığınız karakter varsa **Ctrl+V** ile yapıştırabilirsiniz (sadece ilk satır); **yukarı ok** önceki komutu getirir.
- Eski (dock + dir) ayarlı bir sunucu güncellenince ayarı otomatik çizgilere çevrilir: dock'tan yöne 32 bloklık bir
  giriş yolu, sağında park çizgisi ve her eski nokta için 1 bloklık bir servis çizgisi (`lines` ile kontrol edin).
- Sonra kontrolcüde birimi bağla: `attach alpha base`. Karakolun ayarları sunucudan yönetilir.

**Zemin** (`floor on`, varsayılan): girişin altındaki blok katmanı (`giriş.y - 1`) zemindir. Turtle'lar bu katmana
**sadece girişin x,z sütunundan** girer; katmanın başka hiçbir bloğunu kazmaz, oradan geçmez. Karakolun her yerine
zemin döşeyebilirsiniz; tek delik girişin tam altıdır (turtle'lar ilk gelişte açar). Zemin açıkken hiçbir çizgi zemin
katında ya da altında olamaz.
```
 yandan görünüm (giriş yolu east)
   y     [G][=][=][=][=]...     giriş + çizgiler
   y-1   ##[ ]##########...     ZEMİN: sadece girişin altı delik
   y-2   ##[ ]##########...     sütun
   y-3   ##[ ][ ][ ][ ][ ]...   galeri (giriş yolu yönünde); yanında her turtle'ın cebi
```
- Gelirken: lider galeriyi ve sütunu kazar, girişe çıkar; diğerleri kendi katlarından ceplerine gelir, sonra
  hep birlikte galeri → sütun → giriş → yol ağı → park yeri.
- Giderken tersi: park → yol ağı → giriş → sütun → galeri → cep; kazı oradan başlar.
- Zemin bölgesi girişin etrafında en az 32 blok (çizgiler ve bağlı ekip arttıkça büyür). Girişin 2-3 blok altını
  boş bırakın (sütun ve galeri), oraya bir şey kurmayın.
- Turtle'ların zemini bilmesi için ajanın güncel olması gerekir (`update github`; eski ajan için panelde uyarı çıkar).

### Basit karakol (sunucusuz)

Sunucusuz karakol hâlâ tek koordinat + yönle kurulur ve içeride otomatik olarak çizgilere çevrilir: dock'tan
seçilen yöne bir giriş yolu, yolun sağında park çizgisi, dock'un kendisi tek hizmet noktası
(**altına** boşaltma sandığı, **üstüne** yakıt/kömür sandığı; dock bloğu boş kalmalı).

**Terminal:**
```
outpost add base 120 64 -30 east   -- karakol ekle (yön: park sırasının uzanacağı yön)
outpost move base 121 64 -30       -- koordinat değiştir
outpost dir base south             -- park yönünü değiştir
outpost depth base -20             -- otomatik kazı y=-20 katından başlasın (reset: 5 blok alttan)
outpost del base
outposts                           -- listele (bağlı birimlerle)
attach alpha base                  -- sürüyü/birimi karakola bağla (none: ayır)
                                   -- karakol değişince ilerleme sıfırlanır (çalışırken önce DURDUR)
```
**Panel:** `MENU > KARAKOLLAR` → `+ YENI KARAKOL` (ad, koordinat: elle ya da **bir turtle'ın durduğu yer**, park yönü).
Karakola dokununca koordinat/yön değiştirme ve silme. Ekibin `AYAR` menüsünde `Karakol:` satırından bağlanır (ya da `BASLAT` bağlı değilse sorar).
Haritada karakollar turuncu `K` ile gösterilir.

## Blok listeleri (focus / good to have)

| Liste | Davranış |
|---|---|
| **focus** | Aranır: görülünce damara kol gönderilir. Eşyası asla atılmaz. |
| **good to have** | Aranmaz ama kazılırsa tutulur. Sadece envanter **tamamen dolunca** (en küçük yığından) atılır. |
| *(hiçbiri)* | Yakıt hariç, envantere girdiği anda yere atılır. |

- İsimler `minecraft:` olmadan yazılabilir. `*` joker karakterdir: `*iron_ore` hem `iron_ore` hem
  `deepslate_iron_ore` ile eşleşir. Modlu bloklar `create:zinc_ore` gibi yazılır.
- Her bloğun haritadaki **simgesi ve rengi** seçilebilir. Seçilmezse boş beyaz kare olarak görünür.
- Varsayılan focus: elmas, zümrüt, altın, demir, redstone, lapis, kömür, antik kalıntı, nether quartz.
  Varsayılan good: bakır.
- Liste değişince kontrolcü tüm turtle'lara yeni listeyi gönderir (turtle'lar kendi diskine de kaydeder).

### Envanter boşaltma
- Turtle her kazmadan önce boş bir "iş slotu" seçer. Kırdığı bloğu zaten gördüğü için düşen eşyanın
  ne olduğunu bilir (ör. `diamond_ore` → `diamond`; bilmediği eşleşmeleri kendisi öğrenir).
  Eşya iş slotuna düşer, hemen sınıflandırılır: değersizse yere atılır, değerliyse aynı eşyanın yığınına eklenir.
  Böylece her adımda envanterin tamamı taranmaz.
- Gözden kaçan bir şey olursa her `invCheckEvery` (40) harekette bir ve envanter dolunca tam kontrol yapılır.
- Envanter tamamen doluysa sırayla: mod sandığına boşaltma (`dumpChests`), fazla yakıt yığını, en küçük
  good yığını atılır. Envanter yalnızca focus eşyalarla doluysa birim eve döner.

## Çalışma mantığı

1. Her turtle her adımda önündeki, üstündeki ve altındaki bloğu inceler ve **konumuyla birlikte**
   kontrolcüye bildirir (en dıştaki kollar yanlarını da tarar). Kontrolcü bunları 3B haritaya yazar
   (`/hivemap/<chunkX>_<chunkZ>.dat`).
2. Bir cevher görülünce (sürünün zaten kazacağı koridorda değilse) **cevhere en yakın boştaki kol**
   damarı kazmaya gönderilir. Kol, damarı komşu cevherleri takip ederek bitirir ve yerine döner.
   Damar kazılırken o damarın görülen diğer hücrelerine **boştaki kollar da yardıma gider** (her biri farklı
   bir hücreden başlar, birbirinin dibine gönderilmez, loaderların yüklediği alanda kalır). Bir damarda en
   fazla `veinArms` kol çalışır; `1` eski davranıştır (tek kol).
3. Cevher **ana loaderın (M) yüklediği chunk alanının dışındaysa** boştaki bir yedek loader (S1/S2)
   kolun peşinden gönderilir. **Boşta loader yoksa kol gönderilmez** (damar atlanır, panelde "Atla" sayacı).
   Kol ana loader alanında kalacaksa damar takibi o alanla sınırlandırılır.
4. Damar kazılırken lider önce **damar yönüne doğru yanlamasına kayar** (`detourMax`), sonra formasyon
   **`lookAhead` blok daha ilerler** (varsayılan 5) ve yeni cevher arar: yan yana damarlar varsa boştaki kollar
   onlara **aynı anda** gider, ekip her damar için ayrı ayrı durmaz. Damardaki kolun bölgesi ana loaderın (M)
   yüklü alanından çıkacaksa ilerlemez. Damarını bitiren kol önce ayrıldığı yere döner, sonra kendi kolonunu
   kazarak formasyona yetişir (koridorda boşluk kalmaz). `lookAhead=0` eski davranıştır (damar bitene kadar bekle).
   Tüm damar işlemleri bitince sürü **eski rotaya geri döner** ve ilerlemeye devam eder.
5. Loaderların yakıtı azalınca önlerindeki turtle (lider → M → S1 → S2) arkasını dönüp kömür aktarır.
6. Envanter dolarsa, yakıt eve dönmeye yetmeyecek seviyeye inerse ya da rota bittiyse sürü
   başlangıç noktasına döner, park eder ve altlarında sandık varsa yükü boşaltır.

Konumlar GPS ile alınır, sonra hareketle takip edilir (her 100 harekette GPS ile doğrulanır).
Turtle/kontrolcü yeniden başlarsa kaldığı yerden devam eder (bekleyen komut tekrar gönderilir).

## Gerekenler

- Çalışan bir **GPS kulesi** (4 bilgisayar + kablosuz/ender modem, `gps host`).
- **Kontrolcü**: bilgisayar + kablosuz veya **ender modem** (uzak mesafe için ender modem önerilir),
  isteğe bağlı **gelişmiş monitör** (en az 4x3 önerilir).
- **Miner (x7)**: turtle + elmas kazma + kablosuz/ender modem. Başlangıçta biraz kömür.
- **Chunk loader (x3)**: turtle + Advanced Peripherals **Chunky Turtle** upgrade'i + kablosuz/ender modem.
  Bol kömür/kömür bloğu koyun (loaderlar kazamaz, yakıtı ancak aktarımla alır).
  Advanced Peripherals ayarındaki chunk yükleme yarıçapını `loaderRadius` ile aynı yapın
  (koridorun tamamının yüklü kalması için en az 1 önerilir).

## Kurulum

Kontrolcüde:
```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hivemind/install.lua controller
```
Her miner turtle'da:
```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hivemind/install.lua miner
```
Her loader turtle'da (chunky upgrade otomatik algılanır, yine de belirtmek iyidir):
```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hivemind/install.lua loader
```
> Not: Dosyalar `main` dalından indirilir. Başka bir daldan kurmak için `install.lua` içindeki `BRANCH`'i değiştirin.

Kurulum `startup.lua` yazar; bilgisayarlar yeniden başlayınca program otomatik açılır.

## Kullanım

Asıl kazı yöntemi **otomatik kazıdır**: ekibi kur, bir karakola bağla, `BASLAT`'a bas. Gerisini sistem yapar
(kat kat iner, her rotadan sonra karakola dönüp boşaltır ve yakıt alır). Elle kontrol isteyen için düğmeler
`ELLE` menüsünde durur.

1. Turtle'ları maden girişindeki açık bir alana koyun. Ekranda konum ve "Kontrolcu" görünmeli.
2. Bir karakol kurun (aşağıda **Karakollar**; panelde `MENU > KARAKOLLAR`).
3. Panelde `+ YENI` ile ekip oluşturun: **solo** (tek miner), **grup** (miner + loader) ya da **sürü**
   (gruplardan, üst üste katmanlar). `OTO-SURU` boştaki turtle'ları kendisi gruplara böler.
4. Ekibin kartında **`BASLAT`**. Ekip eksikse boştaki turtle'larla doldurmayı, karakola bağlı değilse karakol
   seçmeyi kendisi sorar.
5. Bitirmek için **`DURDUR`**: ekip karakola dönüp park eder ve **sefer raporu** (skor tablosu) açılır.
   Tekrar `BASLAT`'a basınca yarım kalan rotaya kaldığı yerden devam eder.

Terminalden aynısı:
```
solo kazici 12            -- #12 numaralı miner ile solo (id verilmezse boştaki ilk miner)
autoswarm alpha 3         -- ya da: boştaki turtle'ları 3 gruplu bir sürüye böl
attach alpha base         -- karakola bağla
baslat alpha              -- otomatik kazı
durdur alpha              -- karakola dön, park et (sefer raporu)
```

### Panel

Ana ekran solda kuş bakışı harita, sağda seçili ekibin kartı:

```
 alpha (SURU, 2 grup)  K:base           <- ad, tür, bağlı karakol
 [KAZIYOR] OTOMATIK KAZI                <- durum
 Suru kaziya basladi                    <- son mesaj / dönüş sebebi
 Kat y=52  DOGU (1/4)  0 rota bitti     <- otomatik kazının yeri
 Rota [##########----------]  48%       <- rota ilerlemesi
 Ekip 13/13 cevrimici  min yakit 1.976
 Sefer 14 dk  1.204 blok kirildi
 [           DURDUR           ]         <- tek büyük düğme: BASLAT / DURDUR
 [EKIP] [AYAR] [ELLE] [SKOR]
 ! #12 alpha-g2/L3 1 dk'dir sinyal ...  <- bu ekibe ait uyarılar (dokun: ayrıntı)
 KATMANLAR / TURTLE'LAR                 <- her turtle: yakıt çubuğu + ne yaptığı
```

Metin/sayı gereken her yerde monitörde **dokunmatik klavye** açılır. Dar monitörde (50 karakterden az)
harita gizlenir, `MENU > HARITA` ile tam ekran açılır.

| Yer | Ne yapar |
|---|---|
| Üst bar: sekmeler | Ekipler. `*` = otomatik kazıda. Sekme turuncu/kırmızıysa o ekipte uyarı var |
| Üst bar `+ YENI` | Yeni **grup**, **solo**, **sürü** (hazır gruplardan) veya **oto-sürü** |
| Üst bar `MENU` | Skor tablosu, uyarılar, turtle listesi, tam ekran harita, 3D, karakollar, blok listeleri, cevherler |
| Üst bar `! N UYARI` | Uyarılar sayfası (yoksa yeşil "sorun yok") |
| `BASLAT` / `DURDUR` | Otomatik kazıyı başlat / ekibi karakola döndür |
| `EKIP` | Slot slot turtle ata veya çıkar, `OTOMATIK DOLDUR` |
| `AYAR` | Karakol, başlangıç, yön, tüm sayısal ayarlar, `EKIBI SIL` |
| `ELLE` | Elle kontrol: `YERLES`, `TEK ROTA KAZ`, `DURAKLAT`, `GERI CAGIR`, `ACIL DUR`, rota başlangıcı/yönü, `ROTAYI SIFIRLA`. Otomatik kazı açıkken önce otomatiği kapatmayı önerir |
| `SKOR` | Bu ekibin sefer raporları |
| Harita (alt satır) | `Y-` `Y+` katman, `TAKIP`, `< ^ v >` kaydır, `ORTALA` |

### Sefer raporu (skor tablosu)

Ekip karakola döndüğünde (`DURDUR`, yakıt/envanter dolması, rota bitmesi) bir sefer raporu oluşur ve panelde
kendiliğinden açılır (dokunulmazsa 2 dk sonra kapanır, `MENU > SKOR TABLOSU`'nda kalır):

- Dönüş sebebi, seferin süresi, toplam kırılan blok, cevher, damar, aktarılan kömür, yürünen yol,
  karakola teslim edilen eşya.
- Her turtle için bir satır: kırdığı blok, cevher, aktardığı kömür, yol, damar ve **puan** (çubukla).
  İlk üç sarı/gri/turuncu; altta unvanlar: **MVP**, **Cevher avcısı**, **Yakıtçı**, **Gezgin**.
- `TUM ZAMANLAR`: her turtle'ın bu kontrolcüdeki toplam işi.

Puanlar tamamen eğlence içindir: blok 1, cevher 10, bitirilen damar 25, başka turtle'a aktarılan kömür 8,
5 blok yol 1, loader için chunk yükleyerek geçen her dakika 2 puan (`lib/score.lua`, `S.PTS`).
Terminal: `score` (son rapor), `score 3` (sondan 3.), `score all` (tüm zamanlar).

### Uyarılar (gözcü)

Turtle'lar kolayca kaybolabildiği için kontrolcü birkaç saniyede bir her şeyi kontrol eder. Sorunlar üst barda
`! N UYARI`, ekip kartında ve ilgili sekmenin renginde görünür; dokununca ayrıntı, **ne yapmalı** önerisi,
`HARITADA GOSTER` (son konumu haritada işaretler) ve `GIZLE` çıkar. Sorun çözülünce uyarı kendiliğinden kapanır.

| Durum | Uyarı |
|---|---|
| Turtle sinyal vermiyor | 15 sn: uyarı, 60 sn: kritik. Son konum yüklü alanın (loader / karakol) dışındaysa "chunk dışı?" notu; çözüm: yanına gidin, chunk yüklenince turtle açılır ve devam eder |
| Bir işte takılı | Komut süresinden uzun sürdü (yürüme 4 dk, damar `veinTimeout`+1 dk, hizmet 3 dk...) **ve** 2 dk'dır kıpırdamıyor |
| Ekip hareketsiz | Çalışan ekipte hiçbir turtle 4 dk'dır hareket etmedi (10 dk: kritik) |
| Yerleşme / dönüş çok uzun | Yerleşme 20 dk'yı, karakola dönüş 40 dk'yı geçti |
| Yüklü alanın dışında | Gruptaki bir miner, loaderlarının yüklediği chunk alanının dışına çıktı |
| Yakıt | Yakıt 150'nin altında ve yanında kömür yok / yakıt bitti |
| Art arda başarısızlık | Bir turtle 4 komutu üst üste yapamadı (sebebiyle) |
| Envanter dolu, GPS yok, hiç bağlanmadı, eski ajan sürümü | |
| Otomatik kazı takıldı | Ekip duraklamış/hata vermiş; rota yeniden deneniyor (3 denemeden sonra atlanır) |
| Karakol | Sunucu çevrimdışı, sunucu uyarısı (yakıt yok, depo dolu), yakıt noktası boş, yol ağı 10 dk'dır kilitli, kullanılamayan çizgi/nokta |

Kontrolcüye bir **hoparlör** (speaker) bağlıysa yeni kritik uyarıda ses çıkar; Advanced Peripherals
**chatBox** bağlıysa uyarı oyun sohbetine de yazılır. Terminal: `alerts`.

### 3B ASCII görüntüleyici

Scratch'teki "2D motorda 3D" raycaster'lar gibi: ekrandaki her karakter için kameradan bir ışın atılır ve
haritada blok blok ilerlenir (3D DDA). Işın ilk dolu bloğa çarpınca uzaklığa göre `@ % # * + = - : .`
(yakından uzağa) karakteri, blok türüne göre renk seçilir. Taş yüzeye göre gölgelenir (üst/alt açık,
yanlar koyu); listedeki bloklar kendi renginde, yakındaysa kendi simgesiyle çizilir. Bilinmeyen hücreler ve
hava saydamdır, yani sadece turtle'ların gördüğü yüzeyler görünür. Turtle'lar slot harfiyle (`@ < > M s`) çizilir.

İki kamera modu var:
- **ORBIT** (varsayılan): Blender'da bir objeye odaklanmak gibi. Kamera haritanın tam ortasına (bilinen
  blokların sınır kutusunun merkezine) bakar ve onun etrafında küre yüzeyinde döner, yakınlaşır/uzaklaşır.
- **YURU**: birinci şahıs; kamera haritanın içinde yürür (tünellerin içini görmek için).

Işınlar haritanın sınır kutusuna kırpılır; uzaktan bakarken boş uzayda boşuna ilerlenmez.

- **Panel:** `MENU > 3D GORUNUM`.
  - Orbit: `<<` `>>` etrafında dön, `UST` `ALT` yukarıdan/aşağıdan bak, `YAKIN` `UZAK` zoom, `< ^ v >` hedefi kaydır.
  - Yürü: `<<` `>>` dön, `ILERI` `GERI` `SOL` `SAG` `YUKARI` `ASAGI`, `BAK^` `BAKv`.
  - Ortak: `MERKEZ` (haritanın ortasına odaklan), `LIDER` (seçili birimin liderine odaklan), `MOD` (orbit/yürü),
    `XRAY` (sadece focus/good bloklar ve turtle'lar), `DETAY` (tam/yarım çözünürlük), `KAPAT`.
- **Terminal:** `view [ad]` (ad verilirse o birimin liderine odaklanır).
  - Orbit: oklar dön, `W`/`S` yakın/uzak, `A`/`D`/`R`/`F` kaydır.
  - Yürü: `WASD` yürü, oklar bak, `R`/`F` yukarı/aşağı.
  - Ortak: `C` merkez, `L` lider, `M` mod, `X` xray, `Z` detay, `Q` çıkış.

Kare sadece kamera hareket edince ya da 3 saniyede bir (turtle'lar ilerledikçe) yeniden hesaplanır.

### Terminal

Blok listeleri:
```
blocks                                   -- listeleri göster
block add amethyst_block focus $ purple  -- simge ve renk isteğe bağlı
block add *granite good
block move *copper_ore focus
block sym amethyst_block o
block color amethyst_block magenta
block del amethyst_block
block reset                              -- varsayılan listeler
```
Renkler: white orange magenta lightBlue yellow lime pink gray lightGray cyan purple blue brown green red black

Diğer komutlar: `list` (turtle'lar), `units` (sürü/grup/solo), `info <ad>`, `unassign <id>`,
`del <ad>`, `log [n]`, `ores` (haritadaki kazılmamış cevherler), `save`, `exit`.

```
baslat <ad>         -- otomatik kazı (asıl yöntem)
durdur <ad>         -- otomatik kapanır, ekip karakola döner; sefer raporu
auto                -- tüm ekiplerin otomatik kazı durumu
auto off <ad>       -- sadece otomatiği kapat (ekip şu anki işine devam eder)
score [n|all]       -- sefer raporu / tüm zamanlar skor tablosu
alerts              -- uyarılar
deploy|start|pause|recall|stop <ad>   -- elle kontrol (otomatik kapalıyken)
reset <ad>          -- rotayı sıfırla (ilerleme + başlangıç silinir, yön kalır)
update [id]         -- turtle kodunu uzaktan güncelle (/hivemind/agent_src/ içeriğini gönderir)
update github [id]  -- turtle dosyalarını GitHub'dan (main) agent_src'ye indirir ve gönderir
```

### Otomatik kazı

Karakola bağlı bir solo, grup veya sürü `BASLAT` ile otomatik kazar. Kazı karakolun 5 blok altından başlar.
Her yön (doğu, güney, batı, kuzey) bir **gidiş-dönüş**tür:

```
 yan görünüm (doğu)
 karakol
   |
   +==gidiş (kat y)=========================>  rota sonu
                                              |  kat aralığı kadar iner
   <==dönüş (kat y - aralık), kazarak==========+
   |
   karakola çıkış: boşalt, yakıt al, sıradaki yön
```

Gidiş bitince ekip karakola boş tünelden dönmez; bir alt kata (solo/grup 3 blok, sürü katman sayısı ×
`layerGap` blok) inip karakola doğru **kazarak** döner. Dönüş de normal kazıdır: cevher görülünce damara kol
gider, skor tablosunda sayılır. Böylece her yolculukta iki kat kazılır. 4 yön bitince alttaki boş kat çiftine
inilir. **Aynı karakola bağlı birden fazla ekip aynı anda otomatik kazabilir**: her ekip karakolun
altında kendine ayrı bir kat bandı ayırır, birbirinin katına girmez. Karakol sıradaki boş katı hatırlar
(karakol sayfasında `siradaki kat`: dokununca **sıfırlanabilir** ya da **başka bir y'ye ayarlanabilir**; üstteki katlar
zaten kazılıysa daha derin bir y yazın. Terminal: `outpost depth <karakol> <y|reset>`).

- `DURDUR`: otomatik kapanır, ekip karakola döner (yakıt için dönüyorsa hizmetten sonra devam etmez).
- Tekrar `BASLAT`: yarım kalan rotaya kaldığı yerden devam eder.
- Takılan rota 30 sn sonra yeniden denenir, 3 denemeden sonra atlanır. Bedrock'a yaklaşınca kazı biter.
- Otomatik kazıdaki ekip elle yönetilemez (`ELLE` menüsü önce otomatiği kapatmayı önerir); başlangıç ve yön
  ayarları otomatik kazı tarafından yönetilir. Diğer ekipler etkilenmez.

### Uzaktan güncelleme

Kontrolcüde `update github` yazın: turtle dosyaları (`agent.lua`, `lib/...`) GitHub'dan (main) kontrolcünün
`/hivemind/agent_src/` klasörüne indirilir ve tüm çevrimiçi turtle'lara gönderilir; turtle'lar yazıp yeniden başlar.
Dosyalardan biri inmezse hiçbir şey gönderilmez. `update github 12` sadece #12'yi günceller.
Kendi dosyalarınızı göndermek için onları `/hivemind/agent_src/` altına koyup sadece `update` yazın.
O sırada kapalı olan turtle'lar için açıldıklarında `update`'i tekrarlayın (tekrar indirmeye gerek yok).
Sadece bu özelliği bilen (ajan sürüm ≥ 2) turtle'lar güncellenebilir; eskiler bir kez elle reboot edilmeli.

### Sürü ayarları

| Anahtar | Varsayılan | Açıklama |
|---|---|---|
| `length` | 256 | Rota uzunluğu (tüm gruplara uygulanır) |
| `layerGap` | 3 | Katmanlar arası dikey mesafe |
| `maxLag` | 2 | Bir grubun diğerlerinden en fazla kaç adım önde olabileceği |

Sürüdeki bir grubun `origin`/`heading`/`length` ayarı sürüden gelir; diğer grup ayarları (ör. `detourMax`)
her grupta ayrı yapılabilir.

### Grup / solo ayarları (`set <ad> <anahtar> <değer>`)

| Anahtar | Varsayılan | Açıklama |
|---|---|---|
| `length` | 256 | Rota uzunluğu (blok) |
| `spread` | 1 | Kollar arası yanal mesafe. >1 daha geniş tarar (tüneller arasında duvar kalır; kollar ve gerekirse lider yanlarına bakar, 3'e kadar arada taranmayan blok kalmaz; daha genişte kalır). Yana kaymada lider loaderların yolunu açar |
| `detourMax` | 4 | Damar için rotadan en fazla sapma (0 = sapma yok) |
| `loaderRadius` | 1 | Chunky turtle yükleme yarıçapı (chunk) |
| `veinMax` | 64 | Bir kolun bir damarda kazacağı en fazla blok |
| `veinArms` | 6 | Bir damara aynı anda gidebilecek en fazla kol (1 = tek kol) |
| `veinRadius` | 12 | Damar takibinin cevherden en fazla uzaklığı |
| `lookAhead` | 5 | Kol damardayken formasyonun ilerlemeye devam edeceği blok (0 = damar bitene kadar bekle) |
| `veinReach` | 24 | Bundan uzak cevherlere kol gönderilmez |
| `fuelMargin` | 150 | Eve dönüş için ekstra yakıt payı |
| `loaderFuelMin` | 1200 | Bu seviyenin altındaki loadera yakıt aktarılır |
| `stepTimeout` | 45 | Bir formasyon adımı için bekleme (sn) |

Genel ayarlar (korunan bloklar, yakıt eşikleri, envanter kontrol sıklığı) `lib/config.lua`'dadır.
Güncellemede kaybolmaması için değişiklikleri `/hivemind/local.lua` dosyasına yazın:
```lua
return { invCheckEvery = 20, minerRefuelAt = 2000 }
```

## Cep bilgisayarı: harita ve madenci takip

Yanında taşıdığın **pocket computer** için uygulama (`personel_computer.lua`). Ana ekranda:
**1 HARITA**, **2 MADENCI TAKIP**, **3 DEPO DURUMU** (eski `storage_server.lua` doluluğu),
**4 DRONE** (kargo dronu kumandası, bkz. `drone/README.md`), **Q CIKIS**.

Uygulama **kontrolcü olmadan da çalışır**: kontrolcü bir dakika bulunamazsa "kontrolcu yok" yazar ve
15 sn'de bir arar; harita (diskteki kopya), depo ve drone bölümleri normal kullanılır. Modem yoksa da
açılır (takılınca kendiliğinden bağlanır).

Madenci tarafı **salt okunurdur**: sadece kontrolcüye soru sorar (ayrı `hivemind_view` protokolü),
turtle'lara hiçbir mesaj göndermez ve kontrolcüye komut veremez. Kontrolcü tarafında bu isteklere
`lib/viewsrv.lua` cevap verir (yalnızca okur, cevabı sadece soran cihaza gönderir).

**Kurulum** (gelişmiş pocket + kablosuz modem; uzak mesafe için **ender modem** önerilir; yön için GPS kulesi):
```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hivemind/install.lua pocket
```
Kontrolcü de bu özelliği bilen sürümle güncellenmeli (`install.lua controller` yeniden çalıştırılır).
Kontrolcü kendiliğinden bulunur; ayrı bir ayar gerekmez.

### Harita uygulaması

- Haritanın kopyası **pocket'ın kendi diskinde** (`/pmap`) durur. Uygulama açıkken kontrolcüye birkaç saniyede bir
  hangi chunk'ların değiştiğini sorar ve sadece değişen katmanları indirir (sana en yakın chunk'lar önce).
  Kontrolcü menzil dışındayken ya da kapalıyken harita ve turtle'ların son bilinen yerleri diskten gösterilir.
  Disk dolmak üzereyse sana en uzak chunk'lar silinir (yaklaşınca yeniden iner). Üst satırda: `12ch` = diskteki
  chunk sayısı, `senk 3` = inmeyi bekleyen chunk, `KOPUK`/`ARIYOR` = kontrolcüye ulaşılamıyor.
- Harita seni (GPS, `☻`) ortalar ve senin katını gösterir; üst = kuzey (`K^`). Renkler monitör paneliyle aynı.
- **Hedef:** bir turtle'a dokun ya da `HEDEF` ile listeden seç (turtle'lar sana yakınlığa göre, karakollar, uyarı noktaları).
  Hedefe giden noktalı çizgi çizilir; hedef ekran dışındaysa kenarda sarı ok çıkar. Bilgi satırı:
  `> #12 45 blok KD, 8 asagi`. Hedef turtle'a tekrar dokunmak ayrıntısını açar.
- **Yol tarifi** (`YOL` ya da bilgi satırına dokun): pusula, yatay mesafe, doğu/batı + kuzey/güney ayrımı ve kaç blok
  yukarı/aşağı. Biraz yürüyünce ok **yürüdüğün yöne göre** döner (`ILERI`, `SAG`, `GERI`...; "Yonun: SAG ON").
  Durunca 30 sn son yürüdüğün yön kullanılır, sonra pusula kuzeye döner.
- Hücreye dokun: blok adı ve koordinatı. Sürükle: kaydır. `-`/`+` kat, `x1/x2/x4` uzaklaştır (her hücre 2x2/4x4 blok,
  en önemli blok gösterilir), `BEN` seni ortala. Başka kattaki turtle'lar gri harfle görünür.

### Madenci takip

| Sekme | İçerik |
|---|---|
| `EKIP` | Her ekip: durum rozeti, son mesaj / dönüş sebebi, rota çubuğu, çevrimiçi sayısı, en düşük yakıt, otomatik kazı katı (gidiş/dönüş). Dokun: ekip ayrıntısı (sefer, uyarılar, gruplar, her turtle'ın yakıt çubuğu ve ne yaptığı, lidere uzaklığın) |
| `HARITA` | Harita uygulamasını açar (geri tuşu buraya döner) |
| `LISTE` | Tüm turtle'lar ekip ekip; kırmızı = kayıp, turuncu = envanter dolu, sarı = görevde. Dokun: turtle ayrıntısı |
| `!N` / `ok` | Uyarılar (kontrolcünün gözcüsünden) ve karakollar. Dokun: ayrıntı, ne yapmalı, haritada göster, yol tarifi |

Turtle ayrıntısı: konum/yön, **sana uzaklığı**, yakıt, kömür, boş slot, şu anki işi ve süresi, son işin sonucu,
art arda hatalar, kıpırdamadığı süre, toplam iş ve uyarıları. `HARITADA GOSTER` haritayı o turtle'a ortalar,
`YOL TARIFI` doğrudan pusulayı açar (kayıp bir turtle'ı bulmaya giderken).

Klavye (normal pocket için de): `Backspace` geri, `Tab`/`1-4` sekme, yukarı/aşağı seç, `Enter` aç;
haritada oklar kaydır, `+`/`-` kat, `z` ölçek, `b` beni ortala, `h` hedef seç, `y` yol tarifi.

## Kontrolcü diski

ComputerCraft bilgisayarlarının diski varsayılan olarak **1 MB**'tır. Kontrolcü bu alanı şöyle idare eder:

- Harita sıkıştırılmış ikili biçimde saklanır (eski metin biçiminden yaklaşık 4-5 kat küçük). Eski harita
  dosyaları ilk açılışta kendiliğinden çevrilir.
- `log.txt` en fazla 48 KB olur; dolunca `log.old.txt`'ye taşınır.
- Kayıt (`state.db`, `reports.db`) önce geçici dosyaya yazılır; disk dolup yazma yarıda kalırsa eski kayıt
  bozulmaz (`state.db.bak` yedeği de tutulur).
- Boş yer 96 KB'ın altına inince haritadan, hiçbir turtle'ın/karakolun yakınında olmayan eski katların
  taş/hava kayıtları silinir (en fazla 10 dakikada bir). Listedeki bloklar (cevherler) her zaman kalır.
- Disk dolmak üzereyken ya da yazılamıyorsa uyarı çıkar.

**Disket (disk drive) pek işe yaramaz**: bir disket yalnızca ~125 KB'tır. Daha fazla yer için oyunun ayar
dosyasında (`<dünya>/serverconfig/computercraft-server.toml`, tek oyunculu dünyada da) şu değeri artırın:
```
computer_space_limit = 10000000   # bayt, varsayilan 1000000
```

## Panel renkleri

Gri = boş/kazılmış, açık gri = taş, siyah = bilinmiyor. Listedeki bloklar kendi simge ve rengiyle
gösterilir (varsayılanlar: kahverengi kömür, pembe demir, turuncu bakır, sarı altın, kırmızı redstone,
mavi lapis, açık mavi elmas, yeşil zümrüt, mor antik kalıntı). `~` mavi su, turuncu lav.
Turtle'lar: `@` lider, `<` `>` kollar, `M` ana loader, `s` yedek loader (sarı = görevde, kırmızı = çevrimdışı).
Turuncu `K` karakol girişi, `Y`/`B` yakıt/boşaltma noktası, `=` yol, `P` park, `S` servis çizgisi; kırmızı `X` uyarıdan "haritada göster" ile işaretlenen nokta.

## Dosyalar

| Dosya | Görev |
|---|---|
| `controller.lua` | Kontrolcü ana programı, komut satırı |
| `agent.lua` | Turtle programı (miner/loader) |
| `lib/unit.lua` | Solo/grup beyni: formasyon, damar dağıtımı, loader takibi, eve dönüş |
| `lib/swarm.lua` | Sürü: grupları katmanlara yerleştirir, birlikte ilerletir |
| `lib/nav.lua` | Turtle hareket, GPS, tarama |
| `lib/map.lua` | 3B harita deposu |
| `lib/astar.lua` | Loaderlar için yol bulma |
| `lib/blocks.lua` | Focus / good listeleri, eşya tahmini |
| `lib/outpost.lua` | Karakol geometrisi (çizgiler: yol ağı, park yerleri, servis noktaları; doğrulama, yol bulma, zemin) |
| `station.lua` | Karakol sunucusu: noktalar + yakıt/genel depo taşıma |
| `lib/panel.lua` | Monitör arayüzü |
| `lib/viewsrv.lua` | Cep bilgisayarı için salt okunur durum ve harita eşitleme sunucusu (`hivemind_view` protokolü) |
| `../personel_computer.lua` | Cep bilgisayarı uygulaması: harita (yerel kopya, yol tarifi) + madenci takip + depo durumu |
| `lib/score.lua` | Sefer istatistikleri, sefer raporu ve puanlar (skor tablosu) |
| `lib/watch.lua` | Gözcü: kayıp / takılı turtle ve diğer sorunlar için uyarılar |
| `lib/render3d.lua` | 3B ASCII görüntüleyici (voxel raycaster) |
| `lib/sched.lua`, `lib/net.lua`, `lib/util.lua`, `lib/config.lua` | Yardımcılar |
| `tools/sim.lua` | Oyun dışı test simülatörü: otomatik kazan 1 solo + 2 gruplu sürü, panel dokunuşları, kaybolan turtle, cep bilgisayarı: harita, yol tarifi, yürüme, kontrolcü kapalıyken diskten açılış (`screen_pocket_*`; sonda cebin hangi protokolle kime mesaj attığı yazılır) (`lua5.4 hivemind/tools/sim.lua`; monitör boyutu `SIM_MON=79x38`, ekran görüntüleri sim klasöründe `screen_*.txt/html`) |

## Bilinen sınırlamalar

- Yakıt aktarımı sadece lider→M→S1→S2 zincirindedir; liderin kömürü bitince zincir durur.
  Loaderlara başlangıçta bol yakıt koyun.
- Envanter boşaltmak için vanilla ender chest çalışmaz (turtle'lar erişemez);
  EnderStorage gibi bir mod sandığı `dumpChests` listesine eklenebilir. Yoksa sürü dolunca eve döner.
- Kazamayan loaderlar, kazılmış alan dışına çıkamaz; düşen çakıl yolu kapatırsa bir sonraki adımda yeni yol aranır.
