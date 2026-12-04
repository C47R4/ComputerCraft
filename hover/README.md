# Hover Araç (CC:Tweaked + Create Aeronautics)

Nozzle'lı encased fan'larla kendini yerden (ve etraftaki bloklardan) uzak tutan, bilgisayarla
dengelenen ve **sırt üstü de aynı şekilde sürülen** hover araç.

- **W/S** ileri-geri, **A/D** sağa-sola döner. Araç sırt üstüyken de W ileri götürür, D yukarıdan
  bakınca sağa döndürür (program ters durduğunu gimbal sensöründen anlar).
- **Space / Shift**: basılı tuttukça yukarı / aşağı iter (bırakınca yükseklik tutma kaldığı yerden devam eder).
- **Ctrl + Space / Ctrl + Shift**: burnu 45° kaldırır / indirir.
- **Q/E**: havada takla (araca göre sola/sağa yuvarlanma). Bırakınca araç en yakın düz duruma
  (düz **ya da** sırt üstü) oturur ve o hâliyle sürülmeye devam eder.

## Tasarım

Resimdeki araca benzer ama biraz daha büyük (yaklaşık 7 geniş × 9 uzun × 5 yüksek):

```
Üstten bakış                       Köşe (yandan)          Takla pervanesi (önden)
         ÖN
  [K]           [K]                 [nozzle]                    ║  ← dik pervane
     ┌─────────┐                    [fan  ↑]                 ═══╬═══
 [T]═│ gövde   │═[T]                [gearbox]◄─ mil (RSC)       ║
     │ PC  RSC │                    [fan  ↓]
     └─────────┘                    [nozzle]
  [K]           [K]
      [İ]   [İ]
        ARKA
K = kaldırma köşesi   T = takla pervanesi   İ = itiş pervanesi
```

- **Kaldırma (K):** her köşede iki fan sırt sırta: üstteki yukarı, alttaki aşağı bakar, ikisinin
  de ucunda nozzle var. Hangisi yere bakıyorsa o taşır; araç ters dönünce diğeri devreye girer.
  Aradaki blok bir **gearbox** olsun ve mili yandan gearbox'a verin: gearbox düz karşı tarafları
  ters çevirdiği için iki fan da dışarı üfler. (Fanları aynı mile doğrudan bağlarsanız biri üfler, biri çeker.)
  Köşedeki iki fan aynı kanala (aynı RSC'ye) bağlı olabilir ya da üst ve alt fanın **ayrı RSC'si**
  olabilir (8 kaldırma kanalı). Ayrıysa program sadece o an **yere bakan** fanları çalıştırır, göğe
  bakanlar durur (`liftIdle`, varsayılan 0): stres yarıya iner. Araç ters dönünce taraflar yer değiştirir.
- **İtiş (İ):** arkada, sol ve sağda yatay (eksen ileri bakan) iki pervane. Hız farkı aracı döndürür.
- **Takla (T):** sol ve sağ kenarda, dışarı uzanan kolların ucunda, ekseni dik (yukarı bakan) iki
  küçük pervane. Biri yukarı, diğeri aşağı iterek aracı yuvarlar; zıplarken ikisi de yukarı iter.
- İtiş ve takla pervaneleri aracın **dikey ortasında** olsun: araç ters dönünce de aynı yerde kalırlar.
  Pervane kanatları kaldırma nozzle'larından daha aşağı inmesin, yoksa yere sürter.

### İtiş ve takla pervaneleri: blok blok

İkisi de drone'daki pervanenin aynısı: **Propeller Bearing** + önüne bir göbek bloğu + etrafına
4 **yelken** (sail), artı şeklinde (3×3). Parçaları drone pervanesinde nasıl birleştirdiysen öyle
(gerekirse super glue). Tek fark pervanenin hangi yöne baktığı.

Katmanlar (aracın yüksekliği 5 blok):

```
y4  üst nozzle
y3  üst fan (yukarı bakar)
y2  gearbox  ← GÜVERTE: gövde, bilgisayar, motor, RSC'ler, bütün miller bu katta
y1  alt fan (aşağı bakar)
y0  alt nozzle
```

**İtiş pervanesi** (2 tane, arkada sol ve sağda, y2 katında):

```
Yandan bakış (sol taraf)                      Arkadan bakış (pervane diski)
 ÖN                               ARKA
 y3                          [Y]                  [Y]
 y2  RSC ═ mil ═ mil ═ [PB►][G]                [Y][G][Y]      PB = Propeller Bearing
 y1                          [Y]                  [Y]         G  = göbek bloğu
                                                              Y  = yelken
```

1. RSC'den gelen mili gövdenin arkasına kadar uzat (ileri-geri yönde).
2. Milin ucuna **Propeller Bearing**: dönen yüzü **arkaya** baksın, mil arka yüzüne değsin
   (yanlış yöne bakarsa wrench ile çevir).
3. Bearing'in önüne (arkasına) 1 göbek bloğu, göbeğin üstüne/altına/sağına/soluna 1'er yelken.
   Disk y1–y3 arasında kalır; nozzle'lardan aşağı inmez, sırt üstüyken de yere sürtmez.
4. Sağ taraf için aynısını yap. İki disk birbirine değmesin (aralarında en az 1 boşluk).

**Takla pervanesi** (2 tane, sol ve sağ kenarın ortasında, dışarı uzanan kolun ucunda):

```
Önden bakış (sağ taraf)                         Üstten bakış (pervane diski, y4)
 y4                     [Y][G][Y]                       [Y]
 y3                        [PB]  ← yüzü YUKARI       [Y][G][Y]
 y2  gövde ═ mil ═ mil ═ mil ═ [GB]                     [Y]
                                ↑ gearbox
```

1. RSC'den gelen mili aracın **yanından dışarı** 3–4 blok uzat (kol). Kol ne kadar uzunsa takla o kadar güçlü.
2. Kolun ucuna **gearbox** (mil yandan girer, üstten çıkar).
3. Gearbox'ın üstüne **Propeller Bearing**: dönen yüzü **yukarı** baksın.
4. Bearing'in üstüne göbek bloğu, etrafına 4 yelken (yatay disk). Disk köşe kolonlarına değmesin.
5. Sol taraf için aynısı.

Pervanelerin hava yönünü baştan doğru tutturmak gerekmez: `hover setup` sorar, yanlışsa
`hover cevir itis` / `hover cevir takla` ile çevrilir.

### Tek bloklu iticilerle (küçük araç)

Bearing'li pervane yerine tek bloklu iticiler de olur; RSC ile dönmeleri ve ters dönünce ters
itmeleri yeter. Kanal sayısını azaltan iki düzen:

- **Çift takla iticisi (1 RSC):** sol ve sağ kenara birer itici, ikisi de yukarı bakar, **aynı
  milde**. Biri yukarı, diğeri aşağı iter: araç takla atar. Kurulumda `3` → `Cift: e` → hangi taraf
  yukarı itiyor. (Zıplarken yardım etmez, sadece takla.)
- **Dönüş iticisi (1 RSC):** aracın ön ya da arka ucuna, **yana** bakan bir itici. Ucu sağa-sola
  iterek aracı döndürür. Tek itiş pervanesi ortadaysa A/D için bu gerekir. Kurulumda `4` → hangi uç → o ucu sağa mı itiyor.

```
Üstten bakış (örnek)
  [K]               [K]          K = kaldırma kolonu
       [takla ↑]                 takla: aynı milde iki itici
[İ]═[GB]═══[PC]═══[GB]═[D→]      İ = itiş (ortada), D = dönüş iticisi (yana bakar)
       [takla ↓]
  [K]               [K]
```

### Motorlar: tek motor, çok kanal

Her hareket eden parçaya ayrı motor gerekmez. Bir (yetmezse iki) **Create: New Age elektrik
motoru** sabit hızda döner, mili gövde içinde dağıtılır. Bilgisayarın ayarladığı her **kanal**,
bu milden beslenen bir **Rotation Speed Controller (RSC)**'dir:

```
[elektrik motoru] ── mil ──┬─ RSC → köşe 1 (gearbox → 2 fan)
                           ├─ RSC → köşe 2 ...
                           ├─ RSC → itiş sol / itiş sağ
                           └─ RSC → takla sol / takla sağ
```

| Yapılış | Kanal (RSC) | Ne olur |
|---|---|---|
| Tam (önerilen) | 4 kaldırma + 2 itiş + 2 takla = **8** | En kararlı |
| Ekonomik | 2 kaldırma (ön, arka) + 2 itiş + 2 takla = **6** | Yan dengeyi takla pervaneleri tutar |
| En ucuz | 1 kaldırma + 2 itiş + 2 takla = **5** | Burun dengesi sadece nozzle'ların yer etkisiyle |

- Takla pervanesi yoksa her şey çalışır, sadece havada Q/E çalışmaz. Tek itiş pervanesiyle A/D dönmez.
- Elektrik motorunu anahtarla en yüksek hıza ayarlayın, enerjisini kesmeyin. Fanlar RPM arttıkça
  çok stres (SU) harcar; ağ durursa (overstress) araç düşer. Yetmezse ikinci motor ekleyin
  (örneğin biri kaldırma fanlarına, biri pervanelere) veya `maxRPM`'i düşürün.

### Gerekenler

| Parça | Neden |
|---|---|
| Create: Avionics + Avionics Controller | Sensörleri ve RSC'leri bilgisayara `ship_...` adlarıyla bağlar. Bilgisayarda wired modem, controller'a **düz kablo** değmeli (drone ile aynı) |
| Gimbal Sensor | Duruş: düz mü, sırt üstü mü, ne kadar yatık (zorunlu) |
| Altitude Sensor | Dikey hız: araç fanların üstünde zıplamasın (önerilir) |
| 2 × Velocity Sensor (biri ön-arka, biri sağ-sol ekseninde) | Tuş bırakınca araç durur: ileri-geri kaymayı itiş pervaneleri, yana kaymayı dönüş iticileri keser. Program açılışta kendisi bulur (önerilir) |
| Radar (Create: Avionics), aşağı bakan; sırt üstü için bir de yukarı bakan | **Yerden yükseklik tutma.** Levitite ile havada kalan araç kendi kendine göğe süzülmez (altitude sensor de gerekir) |
| Ender modem | Cep bilgisayarı kumandası için |
| RSC'ler, encased fan + nozzle, propeller bearing + kanatlar | Yukarıda |

## Kurulum

1. Programları yükleyin:
   - Araçtaki bilgisayar: `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hover/install.lua hover`
   - Cep bilgisayarı: `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hover/install.lua remote`
2. Aracı monte edin (assemble), **yerde ve düz** dururken araçtaki bilgisayarda `hover setup`:
   - Bütün RSC'leri 0'a çeker.
   - Aracın monte edildiği andaki **ön** yönünü sorar (F3'te `Facing`).
   - Her RSC'yi cevap verene kadar 3 sn döndürür, 1.5 sn durdurur ve ne olduğunu sorar:
     - `1` kaldırma fanı → hangi köşe → bu kanal **alt**, **üst** ya da **ikisi** birden mi → nozzle'lardan hava **dışarı** çıkıyor mu?
     - `2` itiş pervanesi → sol / sağ; aracı **ileri** itiyor mu?
     - `3` takla iticisi → çift mi (iki itici aynı milde)? tek ise konumu (1-8: köşeler, ön, arka, sol, sağ); o tarafı **yukarı** itiyor mu?
     - `4` dönüş iticisi → ön / arka uç; o ucu **sağa** itiyor mu?
     - `5` hiçbiri
   - Kumanda cep bilgisayarı ID'lerini sorar (boş = herkes).
3. `hover` ile başlatın (bilgisayar açılınca kendiliğinden başlar), **T** ile fanları açın.
   Cep bilgisayarında `remote`.

Pervanenin yönünden emin değilseniz kurulumda `e` deyin; sürerken ters çıkarsa:

```
hover cevir itis
```

(`takla` / `kaldir` ya da tek bir kanalın adı da olur: `hover cevir ship_rsc_3`)

## Tuşlar (bilgisayarda ve cep kumandasında aynı)

| Tuş | İşlev |
|---|---|
| T | Fanları aç (2 sn'de hızlanır) / kapat |
| W / S | İleri / geri |
| A / D | Sola / sağa dön (sırt üstüyken de yukarıdan bakınca aynı yöne). Bırakınca dönüş durur |
| Space | Basılı tuttukça yukarı it: fanlar tam hız, takla iticileri yukarı |
| Shift | Basılı tuttukça aşağı it: fanlar durur, takla iticileri aşağı |
| Ctrl + Space / Ctrl + Shift | Burnu kaldır / indir (en fazla `noseAngle` = 45°). Ctrl basılıyken yükseklik tutulmaz; Ctrl tek başına: burun düz |
| Alt | Turbo (itiş tam hız) |
| Q / E | Havada sola / sağa takla |
| R / F | Radar varsa hedef yükseklik +0.5 / −0.5 blok; yoksa kaldırma hızı +16 / −16 RPM. Kaydedilir |
| K, K | Acil durdurma (1.5 sn içinde iki kez): her şey durur |

Takla için: Space ile yüksel, havadayken E'yi basılı tut. Yarım dönüşü geçince bırak; araç sırt
üstü oturur ve aynı tuşlarla sürülmeye devam eder. Yarımı geçmeden bırakırsan geri düzelir.

## Nasıl çalışır

- **Duruş:** gimbal'in yerçekimi vektöründen aracın ön ekseni etrafındaki dönüşü (`takla`, 0 = düz,
  ±180 = sırt üstü) ve burun açısı hesaplanır.
- **Kaldırma:** fanlar `liftRPM`'de döner; nozzle yere yaklaştıkça daha çok iter, böylece araç
  kendi yüksekliğini bulur. Altitude sensor'ün dikey hızıyla zıplama sönümlenir. Alçalan köşenin
  fanı hızlanır (denge). Bir fan hep aracı yerden **uzaklaştırdığı** için aynı formül sırt üstüyken de çalışır.
- **Yerden yükseklik (radar):** aşağı bakan radar saniyede 2 kez yere uzaklığı ölçer, arada
  altitude sensor ile takip edilir. Araç `holdHeight` (4 blok) yükseklikte tutulur: alçaksa kaldırma
  fanları hızlanır, yüksekse fanlar yavaşlar ve **takla iticileri aracı aşağı çeker**. Levitite gibi
  sabit bir kaldırma fazlası zamanla öğrenilir (ekranda `guc`). Radar yeri göremiyorsa (256 bloktan
  uzak) araç olduğu irtifada kalır. Sırt üstüyken yukarı bakan radar kullanılır (`ship_radar_down_0`
  / `ship_radar_up_0` adlarından anlaşılır; kurulum gerekmez). Radar kendi aracını görüyorsa ekranda
  "radar ENGELLI" yazar: önünü açın.
- **Fren:** W/S bırakılınca ileri velocity sensor'e göre itiş pervaneleri ters iterek aracı durdurur.
  Dönüş iticisi (yana iten) varsa yan sensörle yana kaymayı da keser. Sensör yoksa araç kayarak yavaşlar.
- **Dönüş:** gimbal'in açısal hızıyla (yukarıdan bakınca) dönüş hızı kontrol edilir. Sırt üstüyken
  pervanelerin döndürme yönü dünyaya göre ters olduğu için program farkı ters uygular.
- **Köşede takla iticileri:** 4 köşeye konursa sol-sağ farkı takla attırır, ön-arka farkı burnu
  her zaman (havada da, sırt üstü de) yere paralel tutar; araç yamuk durup W'de yere/göğe fırlamaz.
- **Takla:** Q/E basılıyken belli bir takla hızı tutulur; bırakınca en yakın düz duruma oturur (`autoFlat`).
- **Gyro ölçeği:** gimbal'in açısal hız birimi araç dönerken açı değişimiyle karşılaştırılıp öğrenilir
  (`gyroK`, kapatınca kaydedilir).

## Ayar (`/hover.cfg`)

```
hover ayar              (tüm ayarları listeler)
hover ayar liftRPM 176  (bir ayarı değiştirir)
hover ayar kYaw varsayilan
```

| Ayar | Varsayılan | Açıklama |
|---|---|---|
| `liftRPM` | 160 | Kaldırma fanlarının hızı (R/F ile de değişir). Yüksek = daha yüksekte süzülür |
| `maxRPM` | 256 | Bütün kanallar için en yüksek hız |
| `kVz` | 25 | Dikey zıplama sönümü. Araç fanların üstünde zıplıyorsa artırın |
| `kpAtt`, `kdAtt` | 3, 1.2 | Kaldırma fanlarıyla denge. Sallanıyorsa `kpAtt` düşürün / `kdAtt` artırın |
| `driveRPM`, `boostRPM` | 200, 256 | Normal ve turbo itiş |
| `kBrake`, `brakeMax` | 40, 256 | Tuş bırakınca ileri-geri fren gücü (RPM / (m/s)). Durunca ileri-geri sallanıyorsa düşürün |
| `kSide` | 40 | Dönüş iticileriyle yana kaymayı durdurma gücü |
| `heightHold` | true | Radar varsa yerden yükseklik tutma |
| `holdHeight` | 4 | Hedef yükseklik (radarın yere uzaklığı, blok). R/F ile değişir |
| `kH`, `holdClimb`, `holdDescent` | 1.2, 4, 4 | Hedefe ne kadar hızlı gitsin (m/s sınırları) |
| `kpH`, `kiH` | 0.3, 0.25 | Yükseklik tutma gücü. Hedefin etrafında yavaşça inip çıkıyorsa `kiH` düşürün; geç toparlıyorsa `kpH` artırın |
| `holdLift`, `holdAir` | 160, 256 | Tutarken kaldırma fanlarına / takla iticilerine verilen ek güç |
| `driveRate` | 2.5 | W/S'nin tam güce çıkma hızı |
| `maxYawRate`, `kYaw`, `yawFF`, `yawMax` | 120, 2.5, 100, 256 | Dönüş hızı (derece/sn) ve kontrolü. Yavaş dönüyorsa `yawFF` artırın; bırakınca sağa-sola sallanıyorsa `kYaw` düşürün |
| `yawSign` | 1 | A/D bırakınca araç giderek hızlanan bir dönüşe giriyorsa `-1` |
| `airRollRate`, `kRoll` | 240, 1.0 | Q/E takla hızı (derece/sn) ve kontrolü |
| `autoFlat` | true | Q/E bırakınca en yakın düz duruma otur |
| `airLevel`, `kpPitch`, `kdPitch` | true, 2.5, 1.2 | Takla iticileri köşelerdeyse (ön/arka) burnu da havada yere paralel tutar. Burun sallanıyorsa `kpPitch` düşürün / `kdPitch` artırın |
| `kpFlat`, `kdFlat` | 2.5, 1.2 | Düzelme kuvveti / sönümü |
| `jumpAir`, `diveAir` | 256, 256 | Space / Shift'te takla iticilerinin yukarı / aşağı itişi |
| `noseAngle`, `noseRate` | 45, 90 | Ctrl ile burnun en fazla açısı (derece) ve dönme hızı (derece/sn) |

## Sorun giderme

- **Bir köşe çöküyor:** o köşenin fanlarından biri çekiyordur (nozzle partikülleri içeri gidiyor).
  Fanları gearbox'ın iki yanına koyun, mili gearbox'a yandan verin. İkisi de çekiyorsa `hover cevir <kanal>`.
- **W geri götürüyor:** `hover cevir itis`.
- **Havada Q sağa, E sola yuvarlıyor / takla sonrası düzelmiyor:** `hover cevir takla`.
- **A/D ters ya da araç durmadan dönüyor:** önce itiş yönü doğru mu (W ileri mi) bakın; sonra `hover ayar yawSign -1`.
- **Araç fanların üstünde zıplıyor:** `kVz`'yi artırın (altitude sensor gerekli) veya `liftRPM`'i düşürün.
- **Gimbal okunamıyor:** controller'a modem değil düz kablo değmeli, araç monte edilmiş olmalı.
- Program çalışırken hata verirse araç bırakılmaz; hata `/hover.err`'e yazılır.

Not: Kod oyunda değil, basit bir fizik simülasyonu ve sahte CC ortamında test edildi (düz ve sırt
üstü sürüş, dönüş, zıplama + takla, yan yatmışken toparlanma). İlk denemeyi açık ve düz bir yerde yapın.
