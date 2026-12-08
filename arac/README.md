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

## Kurulum

Bridge'e değen bilgisayara:
```
wget https://raw.githubusercontent.com/C47R4/ComputerCraft/main/arac/arac.lua arac.lua
```
1. `arac test`: 16 linkin her biri 2 sn çalışır, ekranda hangisi olduğu yazar. Yanlış meme
   üflüyorsa o linkin frekansını düzeltin.
2. `arac ayar`: 2 sn "yüksel" komutu verir, gemi yukarı gitti mi diye sorar. "h" derseniz itiş
   yönü ters çevrilip `/arac.cfg`'ye kaydedilir (hava memeden çıkıp gemiyi ters yöne itiyor mu,
   yoksa gemi memenin yönüne mi gidiyor, bunu öğrenir).

## Sürüş

`arac`:

| Tuş | İşlev |
|---|---|
| W / S | İleri / geri |
| A / D | Sola / sağa kay |
| Q / E | Sola / sağa dön |
| Space / Shift | Yüksel / alçal (basılıyken) |
| R / F | Sabit kaldırma +1 / −1 (0-15, tuşa basmadan da sürekli uygulanır; havada durmak için) |
| 1-9 | Güç |
| X | Hepsini durdur (sabit kaldırma da 0) |
| Backspace / Ctrl+T | Çıkış (tüm linkler 0'a çekilir) |

Program basılı tuşlara göre 16 memenin gücünü hesaplar: istenen yöne iter, gemiyi
yatırmaz (öne/yana devrilme olmaz). Örnek: yükselmek için 4 thruster'ın ALT memeleri, ileri
gitmek için arka thruster'ın 4 memesi + yan thruster'ların ARKA memeleri çalışır.

### Cep bilgisayarından

Bridge'li bilgisayara ve cep bilgisayarına kablosuz/ender modem takın; bridge'li bilgisayarda
`arac` çalışırken cepte:
```
arac kumanda <bridge'li bilgisayarın ID'si>
```
Tuşlar aynı. Kumandadan 0.8 sn mesaj gelmezse gemi kumandayı bırakır (sabit kaldırma dahil).
