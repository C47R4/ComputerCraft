# "+" thruster'lı gemi (CC: Redstone Link Bridge)

Geminin 4 duvarında, duvarla aynı yöne (dışarı) bakan birer "+" thruster var. Her thruster'ın
4 memesi 45° dışa eğik; her memenin altındaki yan yüzde bir Create **Redstone Link** (alıcı)
var. Link sinyal alınca (0-15) o taraftaki meme üfler. Toplam **16 link**.

Duvara takılı thruster'ın 4 linki geminin yönlerine göre adlandırılır:
- **ön / arka duvar** thruster'ı: ÜST, ALT, SOL, SAĞ linkleri
- **sol / sağ duvar** thruster'ı: ÜST, ALT, ÖN, ARKA linkleri

## Frekanslar

**1. slot** thruster'ın duvarı, **2. slot** linkin thruster'ın hangi tarafında olduğu:

| 1. slot (thruster) | | 2. slot (taraf) | |
|---|---|---|---|
| Ön duvar | Beyaz yün | Üst | Tüy |
| Arka duvar | Siyah yün | Alt | Taş |
| Sol duvar | Kırmızı yün | Ön | Ok |
| Sağ duvar | Mavi yün | Arka | Kemik |
| | | Sol | Kırmızı boya |
| | | Sağ | Mavi boya |

| Thruster | Üst | Alt | 3. link | 4. link |
|---|---|---|---|---|
| **Ön duvar** | Beyaz yün + Tüy | Beyaz yün + Taş | Sol: Beyaz yün + Kırmızı boya | Sağ: Beyaz yün + Mavi boya |
| **Arka duvar** | Siyah yün + Tüy | Siyah yün + Taş | Sol: Siyah yün + Kırmızı boya | Sağ: Siyah yün + Mavi boya |
| **Sol duvar** | Kırmızı yün + Tüy | Kırmızı yün + Taş | Ön: Kırmızı yün + Ok | Arka: Kırmızı yün + Kemik |
| **Sağ duvar** | Mavi yün + Tüy | Mavi yün + Taş | Ön: Mavi yün + Ok | Arka: Mavi yün + Kemik |

"Ön", sürerken baktığınız yön.

## Gemiye konacak sensörler

| Parça | Ne için | Gerekli mi |
|---|---|---|
| **Gimbal Sensor** | Geminin öne/yana yatmasını ölçer, program yatan tarafı kaldırarak gemiyi düz tutar | devrilmemesi için evet |
| **Altitude Sensor** | Yükseklik ve dikey hız; GPS'ten hızlı ve doğru | önerilir (yoksa GPS) |
| **Velocity Sensor** ×2 | Biri ileri, biri yan eksende: tuş bırakılınca konum tutma (CC: Sable varsa gerekmez) | konum tutma için |
| **Avionics Controller** + wired modem + kablo | Sensörleri bilgisayara bağlar (drone'daki gibi: bilgisayara wired modem, controller'a **düz kablo** değmeli) | sensörler için evet |

Sensörlerin yönü önemli değil. Program geminin önünü `arac kur` ile öğrenir.

## Kurulum

Bridge'e değen bilgisayara (gemide):
```
wget https://raw.githubusercontent.com/C47R4/ComputerCraft/main/arac/arac.lua arac.lua
```
1. `arac kur`: sensörleri bulur, gemiyi monte ettiğiniz anda **önünün** hangi yöne baktığını
   sorar (F3'teki `Facing`).
2. `arac sinyal`: bridge'i ölçer (3 deneme, 5'er sn):
   1. bir link'e bir kez gönderir (sinyal kalıcı mı?),
   2. bir link'e sürekli tekrar gönderir,
   3. iki link'e aynı anda sürekli gönderir (iki çift birden çalışıyor mu?).
   Cevaba göre gönderme şeklini kaydeder. Bridge sinyali tutmuyorsa (sadece gönderildiği an
   veriyorsa) program 0'dan büyük sinyalleri her tick'te, hepsini aynı anda tekrar gönderir.
3. `arac test`: 16 linkin her biri 2 sn çalışır, ekranda hangisi olduğu yazar.
4. `arac ayar`: 2 sn "yüksel" komutu verir, gemi yukarı gitti mi diye sorar. "h" derseniz itiş
   yönü ters çevrilip `/arac.cfg`'ye kaydedilir.

### Kişisel bridge modu (önerilen)

`mods/ccredstonelinkbridge/` altındaki düzenlenmiş bridge modunda sinyal kalıcıdır ve 16 sinyal tek
çağrıda gönderilir. `arac` bunu kendiliğinden anlar (ekranda `[kisisel bridge]` yazar): sadece değişen
sinyalleri gönderir ve 1 sn'lik watchdog kurar (program donarsa thruster'lar kendiliğinden kapanır).
`arac sinyal` testine gerek kalmaz.

### Bridge yerine Redstone Relay (sinyal yine titrerse)

CC:Tweaked'in **Redstone Relay** bloğu verdiği sinyali tutar; bridge'in sinyal sorunu olmaz.

1. 16 link için 4 relay (her birinin 6 yüzü var, biri modem/kablo için) gemiye konur, wired
   modem + kablo ile bilgisayara bağlanır.
2. Relay yüzlerine Create Redstone Link konur, **verici (transmitter)** moduna alınır, frekansları
   yukarıdaki tablodaki 16 çift olur (her çift bir yüze; hangi yüze olduğu önemli değil).
3. `arac esle`: her relay yüzüne sırayla sinyal verir. Bridge varsa hangi link olduğunu kendisi
   bulup önerir (Enter ile kabul), yoksa hangi memenin üflediğini yazarsınız (örn. `sol ust`).
   Eşleme kaydedilir, sonra program bridge yerine relay'leri kullanır.

## Sürüş

`arac`: açılınca konumunu okur ve **başladığı yükseklikten 2 blok yukarı** çıkıp orada durur.

| Tuş | İşlev |
|---|---|
| W / S | İleri / geri. Hız sensörü varsa modun hızına kadar hızlanır |
| A / D | Sola / sağa dön. Gimbal varsa moda göre hedef dönme hızı tutulur (bkz. 1/2/3); A/D basılı değilken istenmeyen dönme frenlenir. Gimbal yoksa güç `DONUS_GUC` = 0.22 ile çarpılır. Dönme yönü otomatik öğrenilip `/arac.cfg`'ye kaydedilir. |
| Q / E | Yatış (roll): basılı tuttukça gemi o tarafa yatar (`ROLL_HIZI` 20°/sn, en fazla ±`ROLL_MAX` 45°) ve yattığı tarafa kayar; yana düzeltme yapılmaz. Bırakınca `ROLL_DONUS` (30°/sn) hızla kendini düzeltir. E sağ, Q sol tarafı indirir |
| T | Yan hız sensörü testi: gemi 2.5 sn sağa, 2.5 sn sola itilir; sensörün yönü ölçülüp kaydedilir |
| Space / Ctrl | Basılıyken hedef yüksekliği yükselt / alçalt (moda göre 1/2/4 blok/sn). Shift de alçaltır |
| Space ×2 | Yukarı dash: 2 sn (`DASH_UCUS`) boyunca her an, o anda dünyaya göre yukarı iten memeler tam güç çalışır (diğerleri kapalı, denge/dönüş düzeltmesi yok). Ekranda hangi memelerin yandığı yazar. Sonra durduğu yükseklikte kalır |
| Ctrl ×2 | Aşağı dash: 0.5 sn kaldırmayı kesip düşer, sonra durduğu yükseklikte kalır. Başlangıç yüksekliğinin altına inmez |
| 1 / 2 / 3 | Hız modu: YAVAŞ (4 blok/sn, 20°/sn dönüş), NORMAL (12 blok/sn, 45°/sn), HIZLI (40 blok/sn, 75°/sn). Dönme hızı yavaşça artar ve azalır; gemi frenleyemeyeceği kadar hızlı dönmez. Ayarlar `MODLAR` tablosunda |
| X | Acil dur: bütün thruster'lar kapanır, yükseklik tutma kapanır |
| G | Denge kontrolünü aç/kapa (sallanmanın kaynağını bulmak için) |
| - / = | Denge kontrolünü yumuşat / sertleştir (×0.7 / ×1.4) |
| [ / ] | Yükseklik tutmayı yumuşat / sertleştir |
| H | Yükseklik tutmayı aç: **şu anki** yükseklikte durur |
| P | Konum tutmayı ve yan kayma düzeltmesini aç/kapa (ayar `/arac.cfg`'ye kaydedilir) |
| Backspace / Ctrl+T | Çıkış (tüm linkler 0'a çekilir) |

- **Sallanma ayarı:** ekranda son 3 sn'deki en büyük eğim ve yükseklik oynaması yazar.
  Gemi öne/yana yatıp geri geliyorsa `-` ile denge kontrolünü yumuşatın; aşağı yukarı inip
  çıkıyorsa `[` ile yükseklik tutmayı yumuşatın. Ayar `/arac.cfg`'ye kaydedilir.
- **Denge:** Gimbal sensörü varsa gemi yatınca yatan tarafın thruster'ları güçlenir. Varsayılan
  sertlik ×0.2 (`DENGE_KAT`); oyunda `-` / `=` ile değişir ve kaydedilir.
- **Ters dönerse:** thruster'lar kapanmaz; gemi kendini çevirip düzeltir (ekranda `TERS: donuyor`).
  Yükseklik tutma dünyaya göre "yukarı" iter, böylece yatıkken ve dönerken de yüksekliğini korur.
  Durdurmak için X.
- Sinyal varsayılan olarak sadece değişince gönderilir (dokümana göre kalıcı). `arac sinyal`
  başka bir şekil seçtiyse ona göre tekrar gönderilir.
- **Konum:** sırayla irtifa sensörü, CC: Sable, Astrocompass, GPS denenir (ekranda hangisi kullanıldığı yazar).
  Bridge'li bilgisayar gemide olmalı. Konum 1 sn gelmezse kaldırma olduğu gibi kalır, 3 sn
  gelmezse gemi yavaşça alçalır.
- Havada kalmak için gereken gücü uçarken öğrenir ve `/arac.cfg`'ye kaydeder.
- Gemi salınıyorsa (aşağı-yukarı sallanıyorsa) dosyanın başındaki `KP` ve `KD`'yi küçültün;
  hedefe çok yavaş gidiyorsa büyütün.
- **Ctrl'ye dikkat:** CC'de Ctrl+**S** 1 sn basılı kalırsa bilgisayar kapanır, Ctrl+**R** yeniden
  başlatır. Geri giderken alçalacaksanız Ctrl yerine **Shift** kullanın.

Program basılı tuşlara göre 16 memenin gücünü hesaplar: istenen yöne iter, gemiyi
yatırmaz. Örnek: yükselmek için 4 thruster'ın ALT memeleri, ileri gitmek için arka
thruster'ın 4 memesi + yan thruster'ların ARKA memeleri çalışır.

### Ağırlık merkezi ortada değilse

Gemi kalkarken hep aynı tarafa yatıyor ya da takla atıyorsa ağırlık merkezi ortada değildir. Program
gereken sabit düzeltmeyi uçarken öğrenir (ekranda `Agirlik duzeltme: burun … yatis …`). Gemi düz ve sakin
uçtuğu anki değeri çıkışta `/arac.cfg`'ye kaydeder; sonraki açılışta gemi bu düzeltmeyle kalkar.

- Düzeltme sadece gemi sabit yatıkken öğrenilir; sallanırken öğrenmez. 2 sn düz ve sakin uçtuğu anki
  değer kaydedilir. Kaydedilen değer bozuksa: `arac sifirla`.
- Gemi beşik gibi sağa sola sallanıyorsa `-` ile dengeyi yumuşatın; yatıp geri gelmiyorsa `=` ile sertleştirin.
- Ekranda `SINIRDA!` yazıyorsa ağırlık o kadar kayık ki thruster'lar düzeltemiyor: ağır blokları
  ortaya alın ya da thruster'ları ağır tarafa yaklaştırın.
- `Kaldirma` sürekli %100'e yakınsa gemi bu thruster'lar için fazla ağır; dengeye güç kalmaz.

### Kontrol paneli ile (Create Redstone Link)

Kontrol paneli modu her tuşa basıldığında bir Redstone Link frekansına sinyal yollar. Gemideki
bilgisayar bu frekansları **bridge** üzerinden okur (`getLinkSignal`) ve ona göre thruster'ları sürer.
Ayrı bir alıcı link koymaya gerek yok; panel ile bridge'in aynı yüklü dünyada olması yeter.

Paneldeki tuşlara şu frekansları verin (1. slot hep **Pusula**):

| Komut | Klavyedeki karşılığı | 2. slot | Davranış |
|---|---|---|---|
| İleri | W | Ok | basılı tuttukça |
| Geri | S | Kemik | basılı tuttukça |
| Sola dön | A | Kırmızı boya | basılı tuttukça |
| Sağa dön | D | Mavi boya | basılı tuttukça |
| Sola yat | Q | Kırmızı yün | basılı tuttukça (bırakınca düzelir) |
| Sağa yat | E | Mavi yün | basılı tuttukça (bırakınca düzelir) |
| Yüksel | Space | Tüy | basılı tuttukça hedef yükseklik artar |
| Alçal | Shift | Taş | basılı tuttukça hedef yükseklik azalır |
| Acil dur | X | TNT | basıldığı an bir kez |
| Burada tut | H | Örs | basıldığı an bir kez |
| Denge aç/kapa | G | Balçık topu | basıldığı an bir kez |

Başka frekanslar kullanacaksanız:
```
arac panel
```
Her komut için iki eşyayı yazın (örn. `compass arrow`; Enter: aynen kalsın, `-`: kullanma). Program
thruster frekanslarıyla çakışma varsa uyarır, `/arac.cfg`'ye kaydeder, sonra canlı ekranda her
komutun o anki sinyalini gösterir: panelde tuşlara basıp doğru satırın dolduğunu görün.
Sadece canlı ekran için: `arac panel test`.

- Sinyal gücü hareketin gücü olur (15 = tam). Panel hep 15 veriyorsa klavyedeki 1-9 güç ayarı geçerli.
  İstemezseniz dosyanın başında `PANEL_ANALOG = false`.
- Panel, klavye ile birlikte çalışır; cep kumandası bağlıyken kumanda önceliklidir (acil dur/burada tut
  panelden yine çalışır).
- Thruster frekanslarıyla **aynı çift** kullanılmamalı (bridge kendi sinyalini panel sinyali sanar).

### Cep bilgisayarından

Bridge'li bilgisayara ve cep bilgisayarına kablosuz/ender modem takın; bridge'li bilgisayarda
`arac` çalışırken cepte:
```
arac kumanda <bridge'li bilgisayarın ID'si>
```
Tuşlar aynı. Kumandadan 0.8 sn mesaj gelmezse gemi tuşları bırakılmış sayar ve olduğu yükseklikte durmaya devam eder.

## Konum ve yön tutma

W/S bırakılınca gemi önce frenler, yavaşlayınca (veya 2 sn sonra) o noktayı kaydeder ve orada durmaya çalışır.
A/D bırakılınca dönme durur ve o yön tutulur. P ile kapatılabilir.

Yan hız sensörü varsa gemi yana hiç kaymamaya çalışır (P kapalıyken ve W/S basılıyken de). Gemi yatıkken kaldırmanın yana kaçan kısmını bir katsayı olarak öğrenir (ekranda `yan duzeltme x1.60`, hız `YAN_G`); katsayı `/arac.cfg`'ye kaydedilir. Yana itiş tamamen dolduğu halde gemi kayıyorsa yatış o açıyı taşıyamıyordur: program yatışı yavaşça azaltır.

Konumu ölçmek için biri yeterli:
* **2 hız sensörü (velocity sensor):** biri geminin ileri eksenine, biri yan eksenine bakacak şekilde. Bilgisayara kabloyla bağlayın.
* **CC: Sable** kuruluysa ek bir şey gerekmez (dünya konumu + yön).

Ayarlar (`arac.lua` başında): `POZ_P` (blok başına itiş), `POZ_D` (fren), `POZ_MAX`, `YON_P`.
Gemi noktanın etrafında gidip geliyorsa `POZ_P`'yi düşürün; yavaş geri dönüyorsa artırın.
