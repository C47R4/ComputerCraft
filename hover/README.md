# Hover Motoru (CC:Tweaked + Create Aeronautics)

Yerden belli bir yükseklikte süzülen, klavye ya da tabletten sürülen araç. 3 sabit itici var:

- **Yukarı itici** (nozzle): en yakın bloktan uzağa iter, aracı yerden yüksekte tutar.
  Ne kadar hızlı dönerse araç o kadar yüksekte durur.
- **İleri / geri itici**
- **Sağ / sol itici** (burunda): aracı sağa / sola döndürür.
- **Takla itici** (isteğe bağlı, burnun sağında): Q ile aracı ters / düz çevirir.

Her itici bir **Rotation Speed Controller** ile sürülür (creative motor da olur). Elektrik
motorunu anahtarla en yüksek hıza ayarlayın, hızı kontrolcü belirler.

## Gerekenler

| Parça | Neden | Zorunlu mu |
|---|---|---|
| Create: Avionics + Avionics Controller, bilgisayara **düz kablo** ile | Kontrolcüleri ve sensörleri bilgisayara bağlar | evet |
| Ender modem (araç bilgisayarı, pod'lar, tablet) | Tablet ve pod bağlantısı | tablet / pod için evet |
| Velocity Sensor, **ileri** eksende | W/S hedef hıza gider, bırakınca fren yapar | önerilir |
| Gimbal Sensor | A/D bırakınca dönmeyi durdurur; takla için hangi tarafın üstte olduğunu ölçer | önerilir |

İleri sensör yoksa W/S iticiyi doğrudan tam güçte sürer, bırakınca itici durur (araç süzülerek yavaşlar).
Gimbal yoksa A/D bırakınca araç dönmeye devam edebilir (ters yöne basıp durdurun).

### Bir kısım başka seviyedeyse (iple bağlı platform): pod bilgisayarı

Avionics Controller sadece **kendi** seviyesindeki (sublevel) blokları görür. Bir itici ya da sensör
ana bilgisayarın seviyesine iple bağlı ayrı bir seviyedeyse, o seviyeye küçük bir **pod bilgisayarı** koyun:

- Bilgisayar kontrolcülere değsin ya da o seviyedeki avionics controller'a düz kabloyla bağlı olsun
  (bilgisayarda wired modem). Üstünde **ender modem** olsun. `install.lua pod` ile kurun.
- Bir pod o seviyedeki bütün kontrolcüleri sürer, gimbal / velocity sensor varsa onları da okur.
- Bağlantı koparsa pod 1 sn son hızda kalır, sonra yavaşlar (20 RPM/sn) ve araç süzülerek iner.
  Ana bilgisayar da pod 2 sn sessiz kalırsa aracı durdurur.
- Pod başka araca bağlıysa: pod'da `pod reset`, sonra `hover setup`.

## Kurulum

1. Araç bilgisayarı: `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hover/install.lua motor`
2. Pod (gerekiyorsa): `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hover/install.lua pod`, sonra `pod` (açık kalsın)
3. Tablet (cep bilgisayarı): `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hover/install.lua tablet`
4. Araç **yerde** iken araç bilgisayarında `hover setup`:
   - Pod'ları bulup bu araca bağlar, bütün kontrolcüleri 0 RPM'e çeker.
   - Aracı monte ettiğiniz anda **ön** tarafın baktığı yönü sorar (F3'teki `Facing`). Sensörü olan
     pod seviyesinin ön yönünü de ayrıca sorar (genelde aynıdır, Enter).
   - Her kontrolcüyü cevap verene kadar 48 RPM ile 3 sn döndürüp 1.5 sn durdurur ve **hangi itici**
     olduğunu sorar (1 yukarı, 2 ileri/geri, 3 sağ/sol, 4 takla; pod'dakiler `pod#ID:` ile yazılır).
     Sonra yönünü sorar: yukarı kaldırıyor mu / ileri mi itiyor / burnu sağa mı itiyor / burnun
     sağını yukarı mı itiyor.
   - Tablet ID'lerini (boş = herkes) ve aracın adını sorar.
5. `hover` ile başlatın (yeniden açılışta kendiliğinden başlar). Tablette `tablet` ilk açılışta
   aracı arar, listeden seçersiniz.

## Tuşlar (araç bilgisayarında ve tablette aynı)

| Tuş | İşlev |
|---|---|
| T | Çalıştır (yukarı itici `spinUp` sn'de hızlanır) / durdur (yavaşlayıp yere iner) |
| W / S | İleri / geri |
| A / D | Sola / sağa dön |
| Space / Shift | Yukarı / aşağı (yukarı iticinin hızı; bırakınca kalır ve kaydedilir) |
| Q | Takla (aşağıya bakın). Basılı tutulursa başarana kadar dener |
| K, K | Acil durdurma (1.5 sn içinde iki kez): bütün iticiler hemen durur (takla dahil) |

İleri ve sağ/sol itici, yukarı itici tam hıza çıkınca çalışır.

**Tablet dokunmatik:** `GAZ -` / `GAZ +` gazı %25'lik adımlarla ayarlar ve bırakınca **kalır**
(sabit hızla gider); `DUR` gazı sıfırlar. `< SOL` / `SAG >` ve `ASAGI` / `YUKARI` basılı tutulur.
`TAKLA` basılı tutulur (Q gibi). `CALISTIR` / `DURDUR`, `ACIL` (iki kez). Klavyeli tablette W/S basılıyken gazı geçersiz kılar,
`R` gazı sıfırlar, `Backspace` araç değiştirir.

Güvenlik: tabletten 1 sn komut gelmezse araç gazı ve yön tuşlarını bırakılmış sayar (yerinde süzülür).
Bağlantı koparsa tablet gazı 0'a çeker. Araç devrilse de ters dönse de iticiler kesilmez;
kötü bir durumda acil durdurmayı (K, K) kullanın. Çalışırken Ctrl+T programı kapatmaz (önce T ile durdurun).

## Dönüşü durdurma (gimbal ile)

Havada sürtünme az olduğu için A/D bırakınca araç dönmeye devam eder. Gimbal varsa sağ/sol itici
dönmeyi kendiliğinden durdurur. Gimbal'in dönüşü hangi işaretle ölçtüğü önceden bilinmediği için
**ilk dönüşlerde öğrenilir**: çalıştırdıktan sonra A ya da D ile biraz (30°+) dönün. Ekranda
"Donus durdurma: acik" yazınca hazırdır; değer kaydedilir. Dönüş durdurma sallanıyorsa
`yawDamp`'ı düşürün, yetersizse artırın.

## Takla (Q)

- Q'ya basınca gimbal'den aracın hangi tarafının üstte olduğu okunur; hedef bunun tersidir
  (düzse ters, tersse düz). Takla iticisi tam güçte çalışır, araç yan yatma noktasını (90°)
  geçince durur; gerisini aracın kendi momentumu tamamlar.
- Takla **hep havaya doğru** döner: takla itici gövdeye göre hep aynı yöne iter, araç tersken o yön
  yere bakar (araç kendini yerden ittiği için dönemez). Bu yüzden tersten düze çevirirken itici
  **ters** çalıştırılır (`flipReverse`).
- **Q'ya bir an basıldıysa** ve takla `flipTime` (1.5 sn) içinde olmadıysa itici durur, **tekrar
  denemez**. Takladan sonra da araç hiçbir zaman kendi kendine düzeltilmeye çalışılmaz.
- **Q basılı tutulursa** başarısız denemeden sonra `flipPause` (0.7 sn) bekleyip tekrar dener; araç
  geri düşerse yine dener. Bir yere sıkışınca çıkmak için kullanılabilir. Bırakınca biter.
- Takla motor kapalıyken (T ile çalıştırmadan) de çalışır. Acil durdurma (K, K) taklayı da keser.
- Araç terse dönünce A/D yine dünyaya göre aynı yöne döndürür (`flipSteer`) ve dönüş durdurma
  da buna göre çalışır. Ekranda `Durus: DUZ / TERS / YAN` yazar.
- Gimbal yoksa Q takla iticisini `flipTime` kadar çalıştırır (hangi tarafın üstte olduğu bilinemez).
- Takla fazla gelip araç tam tur atıyorsa `hover ayar flipCut -0.5` (itici 60°'de durur);
  az gelip geri düşüyorsa `hover ayar flipCut 0.5` (120°'de durur).

## Ayar (`/hover.cfg`)

Program kapalıyken:
```
hover ayar                (listeler)
hover ayar sideMax 200    (değiştirir)
hover ayar sideMax varsayilan
```

| Ayar | Varsayılan | Açıklama |
|---|---|---|
| `baseRPM` | 96 | Yukarı iticinin hızı (yükseklik). Space/Shift ile değişir |
| `baseRate` | 24 | Space/Shift ile hız değişimi (RPM/sn) |
| `spinUp`, `spinDown` | 3, 3 | Çalıştırma / durdurma süresi (sn) |
| `fwdMax` | 256 | İleri/geri iticinin en yüksek hızı (RPM) |
| `maxSpeed`, `reverseFrac` | 12, 0.5 | Tam gazda hız (m/s), geri giderken oranı |
| `accel` | 4 | Hızlanma / fren sınırı (m/s²) |
| `kFF`, `kpV`, `kiV` | 12, 25, 8 | Hız kontrolü. Hedef hıza ulaşmıyorsa `kFF` artırın |
| `sideMax` | 160 | A/D'de sağ/sol iticinin hızı (RPM). Dönüş hızı bunu belirler |
| `steerSign` | 1 | A/D ters çalışıyorsa -1 |
| `yawDamp` | 3 | A/D bırakınca dönmeyi durdurma gücü. 0 = kapalı |
| `yawSign` | 0 (öğrenilir) | Gimbal dönüş yönü. Yanlış öğrendiyse `hover ayar yawSign 0` |
| `flipSteer` | true | Araç tersken A/D'yi ters çevir (D yine sağa döndürsün) |
| `flipRPM` | 256 | Takla iticisinin hızı |
| `flipTime` | 1.5 | Bir takla denemesinin en uzun süresi (sn) |
| `flipPause` | 0.7 | Q basılıyken denemeler arası bekleme (sn) |
| `flipReverse` | true | Tersten düze çevirirken takla iticisini ters çalıştır (havaya doğru dönsün) |
| `flipCut` | 0 | İticinin durduğu nokta: 0 = 90°, eksi = daha erken, artı = daha geç |

## Sorun giderme

- **A/D ters:** `hover ayar steerSign -1` (dönüş durdurma bunu kendisi takip eder).
- **W ile geri gidiyor / Space ile alçalıyor:** setup'ta o iticinin yön sorusunu ters cevaplamışsınız; `hover setup`.
- **A/D bırakınca araç dönmeye devam ediyor, hatta hızlanıyor:** `hover ayar yawSign 0` ile yeniden
  öğrensin; olmazsa `hover ayar yawDamp 0` ile kapatıp bildirin.
- **"Pod #.. bağlantı yok":** pod bilgisayarı açık mı (chunk yüklü mü), ender modemi var mı?
- **Pod'da "Too long without yielding":** pod'u güncelleyin (`install.lua pod`).
- **Tersten düze takla yere doğru dönmeye çalışıyor:** ters çalışan itici ters itmiyor demektir
  (bazı iticiler dönüş yönünden bağımsız aynı yöne iter). O zaman burnun **sol** tarafına da bir
  itici gerekir; bildirin.
- Hata olursa `/hover.err` dosyasına yazılır.

Not: Kod oyunda değil, basit bir fizik simülasyonunda ve sahte CC ortamında test edildi.
İlk denemeyi açık ve düz bir alanda yapın.
