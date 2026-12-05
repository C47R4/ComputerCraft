# Hover Motoru (CC:Tweaked + Create Aeronautics)

Yerden belli bir yükseklikte süzülen, bilgisayarla dengelenen ve klavye ya da tabletten
sürülen araç.

- **4 köşe iticisi** (nozzle): en yakın bloktan uzağa iter, aracı yerden yüksekte tutar.
  Ne kadar hızlı dönerse araç o kadar yüksekte durur.
- **1 arka itici**: sadece ileri / geri iter.
- Hiçbiri eğilmez. Her itici bir **Rotation Speed Controller** ile sürülür (toplam 5; creative
  motor da olur). Elektrik motorunu anahtarla en yüksek hıza ayarlayın, hızı kontrolcü belirler.

### İticiler başka seviyedeyse (iple bağlı platform): pod bilgisayarı

Avionics Controller sadece **kendi** seviyesindeki (sublevel) blokları görür. Köşe iticileri ana
bilgisayarın seviyesine iple bağlı ayrı bir seviyedeyse ana bilgisayar onların kontrolcülerini göremez.
O seviyeye küçük bir **pod bilgisayarı** koyun:

- Bilgisayar kontrolcülere değsin ya da o seviyedeki avionics controller'a düz kabloyla bağlı olsun
  (bilgisayarda wired modem). Üstünde **ender modem** olsun. `install.lua pod` ile kurun.
- Bir pod birden çok kontrolcü sürer: 4 köşe aynı seviyedeyse **tek pod yeter**. Köşeler ayrı ayrı
  seviyedeyse her birine bir pod.
- O seviyede **gimbal** ya da **velocity sensor** varsa pod onları da okuyup ana bilgisayara gönderir.
  **Gimbal'i köşe iticilerinin olduğu seviyeye koyun**: denge o platformun eğimine göre yapılır.
- Bağlantı koparsa pod 1 sn son hızda kalır, sonra yavaşlar (20 RPM/sn) ve araç süzülerek iner.
  Ana bilgisayar da pod 2 sn sessiz kalırsa aracı durdurur.
- Pod başka araca bağlıysa: pod'da `pod reset`, sonra `hover setup`.

## Gerekenler

| Parça | Neden | Zorunlu mu |
|---|---|---|
| Create: Avionics + Avionics Controller, bilgisayara **düz kablo** ile | Sensörleri ve kontrolcüleri bilgisayara bağlar | evet |
| Gimbal Sensor | Denge (burun / yatış açısı) | evet |
| Velocity Sensor, **ileri** eksende | W/S hedef hıza gider, bırakınca fren yapar | önerilir |
| Velocity Sensor, **yan** eksende | Bırakınca yana kaymayı durdurur | isteğe bağlı |
| Ender modem (araç bilgisayarı + tablet) | Tablet kumandası | tablet için evet |

İleri sensör yoksa W/S arka iticiyi doğrudan tam güçte sürer, bırakınca itici durur (araç süzülerek yavaşlar).

## Kurulum

1. Araç bilgisayarı: `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hover/install.lua motor`
2. Pod (gerekiyorsa, her biri): `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hover/install.lua pod`, sonra `pod` (açık kalsın)
3. Tablet (cep bilgisayarı): `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hover/install.lua tablet`
4. Araç **yerde** iken araç bilgisayarında `hover setup`:
   - Pod'ları bulup bu araca bağlar, kendi ve pod'lardaki bütün kontrolcüleri 0 RPM'e çeker.
   - Birden çok gimbal varsa hangisinin kullanılacağını sorar (köşe iticilerinin seviyesindekini seçin).
   - Aracı monte ettiğiniz anda **ön** tarafın baktığı yönü sorar (F3'teki `Facing`). Sensörü olan
     pod seviyesinin ön yönünü de ayrıca sorar (genelde aynıdır, Enter).
   - Her kontrolcüyü cevap verene kadar 48 RPM ile 3 sn döndürüp 1.5 sn durdurur ve
     **hangi itici** olduğunu sorar (pod'dakiler `pod#ID:` ile yazılır) (1 ön-sol, 2 ön-sağ, 3 arka-sol, 4 arka-sağ, 5 arka itici).
     Köşe için "itki aracı yukarı kaldıran yönde mi?", arka için "aracı ileri mi itiyor?" diye sorar.
   - Tablet ID'lerini (boş = herkes) ve aracın adını sorar.
5. `hover` ile başlatın (yeniden açılışta kendiliğinden başlar). Tablette `tablet` ilk açılışta
   aracı arar, listeden seçersiniz.

## Tuşlar (araç bilgisayarında ve tablette aynı)

| Tuş | İşlev |
|---|---|
| T | Çalıştır (iticiler `spinUp` sn'de hızlanır) / durdur (yavaşlayıp yere iner) |
| W / S | İleri / geri |
| A / D | Sola / sağa (gövde o yana yatar) |
| Space / Shift | Yukarı / aşağı (köşe iticilerinin taban hızı; bırakınca kalır ve kaydedilir) |
| K, K | Acil durdurma (1.5 sn içinde iki kez): bütün iticiler hemen durur |

**Tablet dokunmatik:** `GAZ -` / `GAZ +` gazı %25'lik adımlarla ayarlar ve bırakınca **kalır**
(sabit hızla gider); `DUR` gazı sıfırlar. `< SOL` / `SAG >` ve `ASAGI` / `YUKARI` basılı tutulur.
`CALISTIR` / `DURDUR`, `ACIL` (iki kez). Klavyeli tablette W/S basılıyken gazı geçersiz kılar,
`R` gazı sıfırlar, `Backspace` araç değiştirir.

Güvenlik: tabletten 1 sn komut gelmezse araç gazı ve yön tuşlarını bırakılmış sayar (yerinde süzülür).
Bağlantı koparsa tablet gazı 0'a çeker. Gimbal 3 sn okunamazsa araç yavaşça durup iner.
Çalışırken Ctrl+T programı kapatmaz (önce T ile durdurun).

## Nasıl çalışır

- **Denge:** gimbal'den burun / yatış açısı okunur; ön/arka ve sağ/sol iticilerin hız farkıyla
  gövde düz tutulur. Kargo bir tarafa ağırsa gereken fark düz giderken öğrenilir ve durdurunca
  kaydedilir (`trimP`, `trimR`).
- **Yön verme:** sağa için sağ köşe iticileri yavaşlar, sol hızlanır (`steerRPM`); fark en çok
  **ön** iticilere verilir (`frontBias`), yani en çok ön-sağ yavaşlar. Gövde `maxBank` derece
  sağa yatar, itki sağa eğilir ve araç sağa kayar / burnu sağa döner. Bırakınca gövde düzelir;
  yan sensör varsa kayma da durdurulur.
- **İleri / geri:** ileri sensör varsa arka itici hedef hıza (`maxSpeed`, geride `reverseFrac`)
  `accel` ile yumuşakça çıkar; bırakınca geri iterek fren yapar.

Not: Araç tam yerinde dönemez (dönüş için ayrı itici yok); yön verme gövdeyi yatırarak olur.
İlk denemede dönüş az geliyorsa `maxBank` / `steerRPM`'i artırın.

## Ayar (`/hover.cfg`)

Program kapalıyken:
```
hover ayar                (listeler)
hover ayar maxBank 12     (değiştirir)
hover ayar maxBank varsayilan
```

| Ayar | Varsayılan | Açıklama |
|---|---|---|
| `baseRPM` | 96 | Köşe iticilerinin taban hızı (yükseklik). Space/Shift ile değişir |
| `baseRate` | 24 | Space/Shift ile taban hız değişimi (RPM/sn) |
| `spinUp`, `spinDown` | 3, 3 | Çalıştırma / durdurma süresi (sn) |
| `kpAtt`, `kdAtt`, `kiAtt` | 1.5, 0.6, 0.6 | Denge. Sallanıyorsa `kpAtt` düşürün / `kdAtt` artırın; yavaş düzeliyorsa `kpAtt` artırın |
| `maxBank` | 8 | A/D'de yatma açısı (derece) |
| `steerRPM` | 30 | A/D'de doğrudan sağ/sol hız farkı (taban 100 için) |
| `frontBias` | 0.5 | Yön farkının ön iticilere fazladan payı (0 eşit, 1 sadece ön) |
| `steerSign` | 1 | A/D ters çalışıyorsa -1 |
| `kSide` | 2 | Yan sensörle kaymayı durdurma gücü |
| `rearMax` | 256 | Arka iticinin en yüksek hızı (RPM) |
| `maxSpeed`, `reverseFrac` | 12, 0.5 | Tam gazda hız (m/s), geri giderken oranı |
| `accel` | 4 | Hızlanma / fren sınırı (m/s²) |
| `kFF`, `kpV`, `kiV` | 12, 25, 8 | Hız kontrolü. Hedef hıza ulaşmıyorsa `kFF` artırın |
| `trimP`, `trimR` | 0 (öğrenilir) | Ağırlık dengesizliği. Kargo değiştiyse `hover ayar trimP 0` |

## Sorun giderme

- **Bir köşe çöküyor:** o itici ters itiyor; `hover setup`'ı tekrar çalıştırıp doğru cevaplayın.
- **A/D ters:** `hover ayar steerSign -1`.
- **W ile geri gidiyor:** setup'ta arka itici sorusunu ters cevaplamışsınız; `hover setup`.
- **Gimbal okunamıyor:** controller'a modem değil düz kablo mu değiyor? Araç monte edilmiş mi?
  Gimbal pod'daysa pod açık mı, ekranında "Gimbal: var" yazıyor mu?
- **"Pod #.. bağlantı yok":** pod bilgisayarı açık mı (chunk yüklü mü), ender modemi var mı?
- Hata olursa `/hover.err` dosyasına yazılır.

Not: Kod oyunda değil, basit bir fizik simülasyonunda ve sahte CC ortamında test edildi.
İlk denemeyi açık ve düz bir alanda yapın.
