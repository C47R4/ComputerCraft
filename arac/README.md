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
| W / S | İleri / geri |
| A / D | Sola / sağa kay |
| Q / E | Sola / sağa dön |
| Space / Ctrl | Basılıyken hedef yüksekliği yükselt / alçalt (2 blok/sn). Shift de alçaltır |
| 1-9 | Güç (yatay hareket ve dönme) |
| X | Acil dur: bütün thruster'lar kapanır, yükseklik tutma kapanır |
| G | Denge kontrolünü aç/kapa (sallanmanın kaynağını bulmak için) |
| - / = | Denge kontrolünü yumuşat / sertleştir (×0.7 / ×1.4) |
| [ / ] | Yükseklik tutmayı yumuşat / sertleştir |
| H | Yükseklik tutmayı aç: **şu anki** yükseklikte durur |
| Backspace / Ctrl+T | Çıkış (tüm linkler 0'a çekilir) |

- **Sallanma ayarı:** ekranda son 3 sn'deki en büyük eğim ve yükseklik oynaması yazar.
  Gemi öne/yana yatıp geri geliyorsa `-` ile denge kontrolünü yumuşatın; aşağı yukarı inip
  çıkıyorsa `[` ile yükseklik tutmayı yumuşatın. Ayar `/arac.cfg`'ye kaydedilir.
- **Denge:** Gimbal sensörü varsa gemi yatınca yatan tarafın thruster'ları güçlenir. Gemi
  60°'den fazla yatarsa bütün thruster'lar kapanır (ekranda DEVRILDI). H ile devam edilir.
  Gemi denge kurarken sallanıyorsa (hızlı sağa-sola, öne-arkaya) `DENGE_P` ve `DENGE_D`'yi
  yarıya indirin; yavaş düzeliyorsa ya da hep biraz yatık kalıyorsa `DENGE_P`'yi artırın.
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

### Kontrol paneli ile (Create Redstone Link)

Kontrol paneli modu her tuşa basıldığında bir Redstone Link frekansına sinyal yollar. Gemideki
bilgisayar bu frekansları **bridge** üzerinden okur (`getLinkSignal`) ve ona göre thruster'ları sürer.
Ayrı bir alıcı link koymaya gerek yok; panel ile bridge'in aynı yüklü dünyada olması yeter.

Paneldeki tuşlara şu frekansları verin (1. slot hep **Pusula**):

| Komut | Klavyedeki karşılığı | 2. slot | Davranış |
|---|---|---|---|
| İleri | W | Ok | basılı tuttukça |
| Geri | S | Kemik | basılı tuttukça |
| Sola kay | A | Kırmızı boya | basılı tuttukça |
| Sağa kay | D | Mavi boya | basılı tuttukça |
| Sola dön | Q | Kırmızı yün | basılı tuttukça |
| Sağa dön | E | Mavi yün | basılı tuttukça |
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
