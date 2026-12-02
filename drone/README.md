# Kargo Drone (CC:Tweaked + Create Aeronautics)

4 köşesinde eğilebilen pervane (tilt-rotor) olan, bilgisayarla dengelenen ve
klavye ya da cep bilgisayarından kumanda edilen kargo dronu.

Her köşede bir **kanat seti** var:

- **eğim motoru** (creative motor) → **swivel bearing**: pervaneyi öne/arkaya (veya sağa/sola) eğer
- **hız motoru** (creative motor) → **propeller bearing**: pervaneyi döndürür (itki)

## Gerekenler

| Parça | Neden | Zorunlu mu |
|---|---|---|
| **Create: Avionics** modu | Aeronautics bloklarını ComputerCraft'a bağlar (Minecraft 1.21.1 NeoForge, Simulated 1.2.1+) | evet |
| Avionics Controller, bilgisayara kabloyla | Gemideki tüm sensör ve motorları bilgisayara `ship_...` adlarıyla bağlar. Bilgisayarda wired modem, controller'a ise **düz kablo** değmeli (controller'a takılan modem çalışmaz) | evet |
| Gimbal Sensor | Burun/yatış açısı (denge) | evet |
| Altitude Sensor | İrtifa ve dikey hız (irtifa tutma) | evet |
| 2 × Velocity Sensor (biri ileri, biri yan eksende) | Tuşu bırakınca drone yerinde durur; yoksa rüzgârda kayar | şiddetle önerilir |
| **Ender modem** (bilgisayara, pod'lara, cep bilgisayarına) | Kumanda ve pod bağlantısı. Gemideki bilgisayarlar uzak "plot" koordinatlarında durduğu için normal kablosuz modemin menzili yetmeyebilir | kumanda için evet |
| Navigation Table (oku drone'un önüne bakacak) + mıknatıs pusula / harita | Otopilot: hedefe uç, in | isteğe bağlı |
| Rope Winch + creative motor | Kargo halatı indir/topla | isteğe bağlı |

### Hız motoru swivel'in üstündeyse: pod bilgisayarı

Avionics Controller sadece **kendi bulunduğu** gemi gövdesindeki blokları görür. Swivel bearing
pervaneyi ayrı bir alt-gemi olarak döndürdüğü için, hız motoru swivel'in döndürdüğü tarafta ise
ana bilgisayar onu göremez. O zaman her köşeye:

- hız motoruna değen küçük bir bilgisayar + ender modem koyun, `pod.lua` kurun.

Ana bilgisayar hız komutunu pod'a gönderir. Bağlantı koparsa pod 2 sn son hızda kalır, sonra
yavaşça (10 RPM/sn) yavaşlar, drone yumuşakça alçalır.

Hız motoru ana gövdedeyse pod gerekmez; kurulum onu doğrudan bulur.

## Kurulum

1. Programları yükleyin:
   - Ana bilgisayar: `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/drone/install.lua drone`
   - Her pod: `... install.lua pod`
   - Cep bilgisayarı: `... install.lua remote`
2. Pod'ları açın (ekranda "eslesmedi" yazar).
3. Drone **yerde**, pervaneler **dik** iken ana bilgisayarda `drone setup` çalıştırın:
   - Drone'u monte ettiğiniz andaki **ön** yönünü sorar (F3'teki `Facing`).
   - Her motoru biraz çevirip hangi swivel'i oynattığını kendisi bulur (eğim motorları).
   - Her pervaneyi 20° eğer: **hangi köşe** ve pervanenin tepesi **hangi yöne** eğildi diye sorar.
   - Her hız motorunu/pod'u 48 RPM ile 3 sn döndürür: **hangi köşe** ve hava aşağı mı itildi diye sorar.
   - Kalan motoru vinç olarak seçebilirsiniz.
   - Kumanda cep bilgisayarı ID'lerini sorar (boş bırakırsanız herkes kumanda edebilir).
4. `drone` ile başlatın (yeniden açılışta kendiliğinden başlar). Cep bilgisayarında `remote`.

## Tuşlar (bilgisayarda ve cep kumandasında aynı)

| Tuş | İşlev |
|---|---|
| T | Kalkış (3 blok yükselip asılı kalır) / havadaysa iniş |
| W / S | İleri / geri |
| A / D | Sola / sağa kay (kanatlar yana eğilmiyorsa: sola / sağa dön) |
| Q / E | Sola / sağa dön |
| Space / Shift | Yüksel / alçal (bırakınca o irtifada kalır) |
| G | Otopilot (navigation table hedefine uçar, varınca iner) |
| Z / X | Vinç halatı indir / topla |
| K, K | Acil durdurma (1.5 sn içinde iki kez): pervaneler durur, drone düşer |

Uçarken Ctrl+T programı kapatmaz (önce inin). Bilgisayar uçarken yeniden başlarsa
(chunk yüklemesi vb.) kaldığı yerden irtifa tutmaya devam eder.

## Nasıl çalışır

- **Denge:** gimbal sensörünün yerçekimi vektöründen burun/yatış açısı hesaplanır; ön/arka ve
  sağ/sol pervanelerin hız farkıyla düz tutulur.
- **İrtifa:** altitude sensor ile dikey hız kontrolü. Havada asılı kalmak için gereken RPM'i
  (`hoverRPM`) uçarken öğrenir ve kaydeder; ağır kargo takınca kendini ayarlar.
- **Gövde hep düz kalır** (`levelBody = true`): drone hiçbir zaman gövdesini yatırarak hareket etmez,
  sadece kanatlar (swivel'lar) eğilir. Böylece içine konan kargo yerinden oynamaz.
  - Kanatlar öne-arkaya eğiliyorsa: W/S ileri-geri, Q/E ve **A/D dönüş** (yana kayma yok; dönüp ileri gidin).
  - Kanatların bir kısmı yana eğiliyorsa yana kayma da çalışır.
  - Gövde yine de eğilmeye başlarsa (3°'den fazla) kanat eğimi otomatik azaltılır, 10°'de durur.
  - Kanat eğiminin gövdeyi ne kadar devirdiğini ve kargonun bir kenarda olmasını uçarken öğrenip
    önceden karşılar (`ffF`, `ffS` olarak kaydeder).
  - Kalkış, duruş ve kanat eğimi yumuşak yapılır (`accel`, `tiltRate`).
- **Dönüş:** sol kanatlar öne, sağ kanatlar arkaya eğilir.

## Ayar (`/drone.cfg`)

Kurulumdan sonra dosyadaki değerleri değiştirebilirsiniz:

| Ayar | Varsayılan | Açıklama |
|---|---|---|
| `levelBody` | true | Gövde hep düz. `false` yaparsanız eğilemeyen yönde gövdeyi yatırarak gider |
| `kpAtt`, `kdAtt`, `kiAtt` | 1, 1, 0.2 | Denge. Sallanıyorsa hepsini düşürün; yavaş toparlıyorsa `kpAtt` artırın |
| `accel` | 3 | Yatay hızlanma sınırı (m/s²). Kargo için düşük tutun |
| `tiltRate` | 15 | Kanatların eğilme hızı (derece/sn) |
| `maxTilt` | 20 | Pervanelerin en fazla eğim açısı (derece) |
| `maxSpeed` | 10 | Tam tuşta yatay hız (m/s) |
| `maxClimb` | 4 | Tırmanma/alçalma hızı (m/s) |
| `hoverRPM` | 100 | Asılı kalma RPM'i (kendisi öğrenir) |
| `maxYawRate`, `yawSign` | 45, 1 | Dönüş hızı; E'ye basınca sola dönüyorsa `yawSign = -1` |
| `cruiseHeight` | 20 | Otopilotta hedefin kaç blok üstünden uçacağı |
| `autoLand` | true | Otopilot hedefe varınca insin mi |

## Sorun giderme

- **Kalkışta bir köşe çöküyor / takla atıyor:** o köşenin pervanesi havayı yukarı itiyordur.
  `drone setup`'ı tekrar çalıştırıp doğru cevaplayın veya propeller bearing'in thrust yönünü (scroll ayarı) çevirin.
- **Pervaneler eğilmiyor:** swivel bearing'in kilit (locking) ayarını kontrol edin.
- **`peripherals` listesinde `ship_` adları yok / "Sensorlere ulasilamiyor":** controller'a modem değil düz kablo değiyor mu? (Controller'a takılan wired modem ağı controller'a bağlamaz, sadece controller'ı tek başına paylaşır.) Bilgisayardaki modem kırmızı mı? Drone monte edilmiş (uçan gemi) mi? Yerde controller hiçbir şeyi bağlamaz.
- **Kumanda bağlanmıyor:** iki tarafta da ender modem olsun; cep bilgisayarının ID'si setup'ta girilen listede olsun.
- **Drone ağır kargoda yavaş kalkıyor:** `hoverRPM` öğrenilene kadar normaldir; ilk uçuşta birkaç saniye bekleyin.

Not: Kod oyunda değil, basit bir fizik simülasyonunda ve sahte CC ortamında test edildi. İlk uçuşu
açık alanda, alçakta yapın; gerekirse `kpAtt/kdAtt` ayarlayın.
