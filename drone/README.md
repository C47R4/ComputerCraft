# Kargo Drone (CC:Tweaked + Create Aeronautics)

4 köşesinde eğilebilen pervane (tilt-rotor) olan, bilgisayarla dengelenen ve
klavye ya da cep bilgisayarından kumanda edilen kargo dronu.

Her köşede bir **kanat seti** var:

- **eğim motoru** (gövdede): kanadı (pervaneyi) öne/arkaya veya sağa/sola eğer.
  Arada swivel bearing varsa açı ondan okunur; yoksa motorun ne kadar döndüğünden hesaplanır.
- **hız motoru** → **propeller bearing**: pervaneyi döndürür (itki)

"Motor" şunlardan biri olabilir (karışık da olur):

- **Creative motor**
- **Create: New Age elektrik motoru + Rotation Speed Controller** (aşağıya bakın)

### Create: New Age elektrik motoru ile

New Age'ın elektrik motorunun ComputerCraft desteği yok: hızı sadece anahtarla (wrench) ayarlanır,
redstone ise motoru yalnızca açıp kapatır. Bilgisayar motorun hızını değiştiremediği için
her motorun çıkışına Create'in **Rotation Speed Controller**'ı konur:

```
[elektrik motoru] → [Rotation Speed Controller] → (dişli/şaft) → propeller bearing / swivel
```

- Elektrik motorunu anahtarla **en yüksek hıza** ayarlayın ve sürekli enerji verin (redstone
  ile kapatmayın). Motor hep aynı hızda döner; pervanenin hızını ve yönünü kontrolcü belirler.
- Bilgisayar **kontrolcüyü** görür (`Create_RotationSpeedController`), motoru değil. Kontrolcü
  creative motorun olduğu yere, aynı şekilde avionics controller'ın gördüğü gövdeye (ya da
  kanattaysa pod bilgisayarına değecek şekilde) konmalı.
- Motorun SU (stres) kapasitesi pervanenin yüksek RPM'deki yükünü kaldırmalı; yetmezse ağ
  durur (overstress) ve drone düşer. Gerekirse advanced/reinforced motor ya da motor extension kullanın.
- Kurulumda (`drone setup`) kontrolcüler creative motor gibi tek tek denenir; aynı sorular sorulur.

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
| Geo Scanner (Advanced Peripherals) | Optik sensör yerine deneme. Aşağıya bakın | isteğe bağlı |
| **Optical Sensor** (Create Aeronautics) ×1–5 | Biri aşağı bakar: yerden mesafe. İleri (ve isterseniz geri/sol/sağ) bakanlar: dağa, ağaca, binaya çarpmadan yavaşlar ve yükselir. Aşağıya bakın | önerilir |
| Rope Winch + motor (creative ya da elektrik motoru + speed controller) | Kargo halatı indir/topla | isteğe bağlı |

### Hız motoru kanadın üstündeyse: pod bilgisayarı

Avionics Controller sadece **kendi bulunduğu** gemi gövdesindeki blokları görür. Kanat ayrı bir
parça olarak döndüğü için, hız motoru kanadın üstündeyse ana bilgisayar onu göremez. O zaman her köşeye:

- hız motoruna (veya o motorun rotation speed controller'ına) değen küçük bir bilgisayar + ender modem koyun, `pod.lua` kurun.

Ana bilgisayar hız komutunu pod'a gönderir. Bağlantı koparsa pod 2 sn son hızda kalır, sonra
yavaşça (10 RPM/sn) yavaşlar, drone yumuşakça alçalır.

Hız motoru ana gövdedeyse pod gerekmez; kurulum onu doğrudan bulur.

## Kurulum

1. Programları yükleyin:
   - Ana bilgisayar: `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/drone/install.lua drone`
   - Her pod: `... install.lua pod`
   - Cep bilgisayarı: `... install.lua remote` (telefon uygulamasını kurar, aşağıya bakın)
2. Pod'ları açın (ekranda "eslesmedi" yazar).
3. Drone **yerde**, kanatlar **düz** (pervaneler yukarı bakıyor) iken ana bilgisayarda `drone setup` çalıştırın:
   - Önce bulduğu tüm motorları / hız kontrolcülerini (ve pod'ları) 0 RPM'e çeker; yeni konan
     kontrolcüler kendi varsayılan hızıyla dönmez.
   - Sorulara cevap verene kadar test edilen motor düzenli aralıklarla çalışır, bakmaya vaktiniz olur:
     kanat/bilinmeyen motor 1 sn ileri, 1 sn geri döner; pervane 48 RPM ile 3 sn döner, 1.5 sn durur.
     Cevaptan sonra motor durur ve başladığı yere geri döner (kanat düz kalır).
   - Drone'u monte ettiğiniz andaki **ön** yönünü sorar (F3'teki `Facing`).
   - Gövdedeki her motoru yavaşça ileri-geri çevirir ve **ne oldu** diye sorar:
     - `1` pervane döndü → hangi köşe, hava aşağı mı itiliyor
     - `2` kanat eğildi → hangi köşe, kanat düz hâlinden eğilirken pervanenin tepesi hangi yöne gidiyor, 1 sn'de yaklaşık kaç derece
     - `3` başka bir şey (vinç vb.)
   - Pod'ların pervanelerini sırayla döndürüp hangi köşe olduğunu sorar.
   - `3` dediğiniz motoru vinç olarak seçebilirsiniz.
   - Kumanda cep bilgisayarı ID'lerini sorar (boş bırakırsanız herkes kumanda edebilir).
4. `drone` ile başlatın (yeniden açılışta kendiliğinden başlar). Cep bilgisayarında uygulama
   kendiliğinden açılır: **6 DRONE**.
5. Swivel bearing olmayan kanatların açısı hesapla takip edilir ve zamanla biraz kayabilir.
   Kanatlar eğik kalırsa drone yerdeyken `drone sifirla` çalıştırın: her köşede ok tuşlarıyla
   kanadı dikleştirip Enter'a basın.

## Cep bilgisayarı (telefon) kumandası

Drone, cep bilgisayarı işletim sistemi **CepOS**'un (`cepos/`) DRONE uygulamasıyla kumanda edilir.
CepOS **madenci sistemi (hivemind) olmadan da çalışır**; kontrolcü bulunamazsa madenci takip
"kontrolcu yok" der, harita / konumlar / depo / drone normal çalışır.

```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/drone/install.lua remote
```
(CepOS'u kurar; `hivemind/install.lua pocket` ve `cepos/install.lua` de aynısını yapar.) Gelişmiş pocket + **ender modem** önerilir;
"yanıma çağır" için GPS kulesi gerekir.

- Ana ekranda **6 DRONE**. İlk açılışta drone aranır, listeden seçilir (seçim `/remote.cfg`'de
  saklanır, eski `remote.lua` ile aynı dosya).
- Panel sadedir:
  - Üstte drone'un **sana uzaklığı** büyük yazılır ("64 BLOK UZAKTA / kuzeydoğu, 17 yukarıda");
    dokununca yol tarifi açılır. Altında durum (YERDE / HAVADA, SANA GELIYOR, TAKIPTE, EVE GIDIYOR...).
  - **CAGIR → KONUMUMA (C):** o anki konumuna (`callOffset` blok yanına) gelir ve iner.
  - **CAGIR → PESIME (P):** peşine düşer: senin `followHeight` (8) blok üstünde, `followDist` (6)
    blok yanında havada durur, yürüdükçe takip eder. **İN'e basana kadar inmez.** Telefon ekranı
    kapalıyken de konumun saniyede bir gönderilir (uygulama açık kalmalı). Konumun 15 sn gelmezse
    olduğu yerde havada bekler. Elle kumanda takibi bitirir.
  - **EVE GONDER (H)**, **KALK / IN (T)**, **ACIL (K, 1.5 sn'de 2 kez)**.
  - **... DIGER (M):** elle kumanda (basılı tutulan yön / yükseklik / vinç tuşları), otopilot,
    dronun yerini ev yapma, uçuş kaydı, drone değiştirme. `Backspace` ana panele döner.
- Klavye kısayolları düğmelerin üstünde yazar ve **sadece o an ekranda görünen düğmeler** için
  çalışır (ana panelde W/A/S/D çalışmaz; DIGER panelinde çalışır).
- DRONE uygulamasından çıkınca (ya da üstüne başka uygulama açılınca) drone 1 sn içinde tuşları bırakılmış sayar (yolculuk, takip ve irtifa
  tutma devam eder).
- Haritada drone turuncu **D** ile görünür (bağlantı yoksa son bilinen yeri gri). D'ye dokunmak
  onu hedef yapar, tekrar dokunmak drone ekranını açar; `HEDEF` listesinde de **DRONE** var.
- Drone kurulumunda kumanda ID'leri girildiyse cep bilgisayarının ID'si (DIGER panelinde yazar)
  listede olmalı.
- Takip için drone bilgisayarı da bu sürümle güncellenmeli (`install.lua drone`).

Eski tek ekranlık klavye kumandası hâlâ var: `install.lua remote_basit` (`remote` / `remote ara`).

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
| C | (cep kumandası) Drone'u yanıma çağır (gelir ve iner) |
| P | (cep kumandası) Peşime düş (İN'e kadar havada takip eder) |
| H | Eve dön |
| J | Dronun şu anki yerini ev olarak kaydet |
| L | Uçuş kaydı aç/kapa |

Uçarken Ctrl+T programı kapatmaz (önce inin). Bilgisayar uçarken yeniden başlarsa
(chunk yüklemesi vb.) kaldığı yerden irtifa tutmaya devam eder. Kalkışta drone yerden
kesilmeden T'ye basılırsa pervaneler yavaşça durur (kalkış iptal).

Program uçarken bir hata verirse drone bırakılmaz, kontrol kaldığı yerden devam eder; hata
`/drone.err` dosyasına yazılır (bana iletmek için). Navigation table veya hız sensörü
okunamazsa drone inmez, onlarsız devam eder. Gimbal/irtifa sensörü 3 sn okunamazsa kanatlar
düzelir ve pervaneler yavaşlayarak drone alçalır.

## Yanıma çağırma ve eve dönüş

Cep kumandasında **C**'ye basınca kumanda GPS ile oyuncunun konumunu alıp drone'a gönderir.
Drone (yerdeyse kalkıp):

1. Başlangıç ile hedefin yüksek olanından `travelHeight` (40) blok yukarı çıkar,
2. hedefe döner ve `cruiseSpeed` (30 m/s) hıza kadar hızlanır (kanatlar `cruiseTilt` 35°'ye kadar eğilir, gövde yine düz),
3. hedefe kadar yüksekte ve tam hızda gider, durabileceği en son mesafede fren yapar (`travelBrake`),
4. hedefe `descendDist` (15) blok kala alçalmaya başlar, oyuncunun `callOffset` (5) blok yanına
   iner (önce hızlı `travelDescent`, son 6 blok yavaş).

**H** ile kayıtlı eve döner. Evi kaydetmek için drone evdeyken bilgisayarında `drone ev`
(veya uçuş ekranında **J**). Yolda herhangi bir hareket tuşuna basmak yolculuğu iptal eder.

### Dronun kendi konumu

Gemideki bilgisayar dünyada değil, uzaktaki bir "plot" alanında durur; bu yüzden normal GPS
gemideki bilgisayara **yanlış konum** verir. Drone konumunu sırayla şuralardan okur:

1. **CC: Sable** modu (önerilen): konum ve yön doğrudan, kesin.
2. Astrocompass modu: sadece konum.
3. GPS: irtifa sensörüyle karşılaştırılır, tutmuyorsa kullanılmaz.

Kontrol için drone bilgisayarında:
```
drone konum
```
"Kaynak: cc_sable" ve doğru koordinatlar görünmeli. Yön bilgisi yoksa (CC: Sable değilse)
navigation table'dan ya da uçarken gittiği rotadan bulunur.

### Uzak mesafe için önemli

- **Chunk yükleme:** Drone uzağa giderken yüklü olmayan bölgelere girer. Bilgisayarı durursa
  drone havada kalır/düşer. Dronun evinin ve yolunun yüklü kalması gerekir (sunucunun chunk
  yükleme modu / chunk loader). Bilgisayar yeniden açılırsa yolculuğa kaldığı yerden devam eder.
- **Engeller:** Optik sensör yoksa drone yolda engel görmez; o zaman dağlık bölgede `travelAltMin`'i
  (örn. 150) yükseltin. Optik sensörle ilgili aşağıdaki bölüme bakın.
- **Ender modem:** Cep kumandası ve drone'da ender modem olmalı (normal modemin menzili yetmez).
- Önce kısa mesafede deneyin.

## Yerden mesafe ve engelden kaçış (optik sensör)

Create Aeronautics'in **Optical Sensor**'ü baktığı yöne bir ışın atar ve çarptığı bloğa olan
mesafeyi verir. Uçan gemide de dünyadaki gerçek blokları görür.

- **Aşağı bakan sensör:** uçarken yer `groundMin` (5) bloktan yakınsa drone yükselir. Elle
  kumandada, takipte ve yolculukta hep çalışır. Yükselen bir yamaca doğru uçarken drone da
  yükselir. Alçalan arazide kendiliğinden alçalmaz, olduğu irtifada kalır. İniş (T / varış) ve
  Shift ile alçalma bu sınırı yok sayar.
- **İleri bakan sensör** (geri / sol / sağ da olur): drone o yöne giderken
  - önünde engel görürse yavaşlar, engele `obstDist` (8) bloktan fazla yaklaşmaz ve engel
    görünmez olana kadar yükselir. Yolculukta seyir irtifası da o kadar yükselir, dağı aşınca
    hemen geri alçalmaz.
  - engel görmese de, sensörün menzili içinde durabileceği hızdan hızlı gitmez (`obstSpeedCap`).
- **Menzil önemli.** Sensörün menzili sunucu ayarıyla sınırlıdır: `simulated-server.toml` içinde
  `optical_sensor_max_range`, varsayılanı **15**. 15 blokla drone en fazla ~6 m/s gider (fren mesafesi
  yetmez). Tek oyunculu dünyada bu ayarı büyütün: 64 → ~14 m/s, 128 → ~21 m/s. Program sensörün
  menzilini kendisi en büyük değere çeker.
- Sensörler gövdeye sabittir. Gövde hep düz kaldığı için (`levelBody`) ışın uçarken de yatay/dik kalır.
- Işın drone'un kendi bloklarına (pervane, ayak, vinç halatındaki kargo) çarpmamalı. Sensörü gövdenin
  dış yüzüne, önü açık olacak şekilde koyun.
- Kurulum: sensörleri Avionics Controller'ın gördüğü gövdeye koyun, sonra drone yerdeyken
  `drone engel` (ya da `drone setup`'ın sonunda sorulur). Her sensör için o anki okumayı gösterir ve
  "govdeye gore nereye bakiyor" diye sorar: `asagi`, `ileri`, `geri`, `sol`, `sag`, `yok`. Hangisi
  olduğunu bulmak için sensörün önüne blok koyup `o` ile tekrar okuyun.
- Uçuş ekranında `Optik: Yer 7  On -` satırı görünür (`-` = bir şey görmüyor).
- Dağ gibi yüksek bir duvarın önünde drone durup duvarın tepesine kadar yükselir; bu uzun sürebilir.

### Geo Scanner (deneme)

Advanced Peripherals'ın **Geo Scanner**'ı da kullanılabilir. Gemideki bilgisayar uzaktaki "plot"
alanında durduğu için tarayıcı araziyi değil sadece drone'un kendi bloklarını görüyor olabilir.
Bu oyunda denenmedi. Program bunu kendisi anlar:

- Geo scanner'ı drone bilgisayarına (ya da Avionics Controller'ın gördüğü gövdeye) koyun. Kurulum
  gerekmez, `drone` açılınca bulunur.
- Drone yerdeyken bir kez tarar. Kalkıp 2+ blok yükselince bir kez daha tarar.
  - İki tarama **aynıysa** tarayıcı plot alanını görüyordur. Ekranda
    `Geo: sadece drone'u goruyor, kullanilmiyor` yazar ve kullanılmaz.
  - **Farklıysa** dünyayı görüyordur. `Geo: dunyayi goruyor ..., aktif` yazar. O andan sonra tarama
    sonuçları optik sensör gibi kullanılır: altındaki 3x3 kareden yere olan mesafe, gidilen yöndeki
    bloklardan engel mesafesi. Yönü bilmesi gerekir (CC: Sable ya da uçarken rotadan öğrenilen yön).
- Sonuç kaydedilir ve her kalkışta yeniden denenir. Uçuş ekranında `Geo:` satırı durumu gösterir.
- Elle deneme: `drone tara` bir kez tarar. Blok sayısını, tam altındaki ilk bloğu ve en çok
  görülen blokları yazar, listeyi `/geoscan.txt`'e kaydeder. Drone'u farklı yerlere götürüp tekrar
  çalıştırın. Sonuç hep aynıysa plot alanını görüyordur. `drone tara 12` daha geniş tarar.
  `drone tara sifirla` kaydedilen sonucu siler.
- Sınırlar: tarama yarıçapı 8'dir. 16'ya kadar çıkar ama enerji ister. İki tarama arasında birkaç saniye beklemek gerekir.
  Tarama arasında drone'un ne kadar yer değiştirdiği hesaba katılır ama yeni giren engeller
  ancak sonraki taramada görülür. Bu yüzden hızlı uçuşta engeli geç görür. Geo scanner hız
  sınırı koymaz (`obstSpeedCap` sadece optik sensörde çalışır). Engel görünce yavaşlar ve yükselir.
- Ayarlar: `useGeo`, `geoRadius`, `geoBelow` (tarayıcının altında drone'un kaç bloğu var),
  `geoFoot`, `geoWide`, `geoUp`. Aşağıdaki tabloda.

## Nasıl çalışır

- **Denge:** gimbal sensörünün yerçekimi vektöründen burun/yatış açısı hesaplanır; ön/arka ve
  sağ/sol pervanelerin hız farkıyla düz tutulur.
- **İrtifa:** altitude sensor ile dikey hız kontrolü. Havada asılı kalmak için gereken RPM'i
  (`hoverRPM`) uçarken öğrenir ve kaydeder; ağır kargo takınca kendini ayarlar.
  - Kalkışta pervaneler yavaşça hızlanır; drone yerden kesildiği anki hız asılı kalma hızı
    kabul edilir, böylece fırlamaz.
  - **Yamaçta kalkış:** drone yerdeyken zemine karşı düzelmeye çalışmaz (eskiden alçak taraftaki
    pervaneler hızlanıp drone'u yukarı kenarının üstünde döndürüyor, yerden kesilince karşı tarafa
    savurup ters çeviriyordu). Yerdeyken hedef, kalkış anındaki eğimdir; yerden kesilince gövde
    `liftLevelTime` (2 sn) içinde yavaşça düzleşir. Bu yüzden yamaçta kalkarken drone biraz
    yokuş aşağı kayabilir. Yerdeyken kalkış eğiminden `tipAbort` (45°) fazla devrilirse motorlar kesilir.
  - Alçalırken pervaneler hiç durmaz, yavaşlayıp drone'u süzülerek indirir.
- **Gövde hep düz kalır** (`levelBody = true`): drone hiçbir zaman gövdesini yatırarak hareket etmez,
  sadece kanatlar (swivel'lar) eğilir. Böylece içine konan kargo yerinden oynamaz.
  - Kanatlar öne-arkaya eğiliyorsa: W/S ileri-geri, Q/E ve **A/D dönüş** (yana kayma yok; dönüp ileri gidin).
  - Kanatların bir kısmı yana eğiliyorsa yana kayma da çalışır.
  - Gövde yine de eğilmeye başlarsa (3°'den fazla) kanat eğimi otomatik azaltılır, 10°'de durur.
  - Kanat eğiminin gövdeyi ne kadar devirdiğini ve kargonun bir kenarda olmasını uçarken öğrenip
    önceden karşılar (`ffF`, `ffS` olarak kaydeder).
  - Kalkış, duruş ve kanat eğimi yumuşak yapılır (`accel`, `tiltRate`).
- **Hız:** kanatlar hız farkına göre eğilir, ayrıca o hızı korumak için gereken eğim uçarken
  öğrenilir (`dragK`, ekranda `surukleme`). Böylece drone hedef hıza tam ulaşır, altında takılmaz.
- **Ağırlık dengesizliği:** kargo bir tarafa ağırsa gereken pervane farkı öğrenilip kaydedilir
  (`trimP`/`trimR`, ekranda `Denge`); sonraki kalkış dengeli başlar.
- **Sönümleme:** gimbal'in açısal hız ölçümü, uçarken açı değişimiyle tutarlı bulunursa
  kullanılır (ekranda `sonum:gyro`); daha az gecikme = daha az sallanma. Tutarsızsa açı farkı kullanılır.
- **Dönüş:** sol kanatlar öne, sağ kanatlar arkaya eğilir.

## Ayar (`/drone.cfg`)

Program güncellenip varsayılan ayarlar değişince eski ayarlarınız yenileriyle değiştirilir
(öğrenilen `hoverRPM` ve `yawSign` korunur). Elle değiştirdiğiniz bir ayar varsa güncellemeden sonra tekrar girin.

Kurulumdan sonra değerleri değiştirmek için (drone yerde, program kapalıyken):
```
drone ayar              (tüm ayarları listeler)
drone ayar kdAtt 2      (bir ayarı değiştirir)
drone ayar kdAtt varsayilan
```

| Ayar | Varsayılan | Açıklama |
|---|---|---|
| `liftLevelTime` | 2 | Yamaçta kalkışta gövdenin yerden kesildikten sonra düzleşme süresi (sn) |
| `tipAbort` | 45 | Yerdeyken kalkış eğiminden bu kadar (derece) devrilirse motorlar kesilir |
| `levelBody` | true | Gövde hep düz. `false` yaparsanız eğilemeyen yönde gövdeyi yatırarak gider |
| `kpAtt`, `kdAtt`, `kiAtt` | 0.5, 2, 0.2 | Denge. Sallanıyorsa `kpAtt` düşürün / `kdAtt` artırın; yavaş toparlıyorsa `kpAtt` artırın |
| `accel` | 3 | Yatay hızlanma sınırı (m/s²). Kargo için düşük tutun |
| `tiltRate` | 8 | Kanatların birlikte (ileri/geri) eğilme hızı (derece/sn) |
| `yawTiltRate` | 30 | Dönüş için kanatların ters eğilme hızı (derece/sn) |
| `maxTilt` | 20 | Pervanelerin en fazla eğim açısı (derece) |
| `maxSpeed` | 10 | Tam tuşta yatay hız (m/s) |
| `dragK` | 0 (öğrenilir) | Hızı korumak için gereken kanat eğimi (derece / m/s). Uçarken öğrenilir, güncellemede korunur |
| `trimP`, `trimR` | 0 (öğrenilir) | Ağırlık dengesizliği için ön/arka, sağ/sol RPM farkı. Uçarken öğrenilir; kargo çok değiştiyse `drone ayar trimP 0` |
| `maxClimb`, `maxDescent` | 3, 1.5 | Tırmanma / alçalma hızı (m/s) |
| `landSpeed` | 0.8 | İniş hızı (m/s) |
| `minLift` | 0.6 | Alçalırken pervaneler asılı kalma hızının bu oranından aşağı inmez; motorlar kapanıp açılmaz, drone süzülerek iner |
| `hoverRPM` | 100 | Asılı kalma RPM'i (kendisi öğrenir) |
| `maxYawRate`, `yawSign` | 45, 1 | Dönüş hızı. Drone kendi kendine giderek hızlanan bir dönüşe giriyorsa `yawSign = -1` (güncellemede korunur) |
| `cruiseHeight` | 20 | Otopilotta hedefin kaç blok üstünden uçacağı |
| `autoLand` | true | Otopilot hedefe varınca insin mi |
| `cruiseSpeed` | 40 | Çağrı / eve dönüşte en yüksek hız (m/s) |
| `cruiseTilt` | 35 | Yolculukta kanatların en fazla eğimi (derece) |
| `travelHeight` | 40 | Başlangıç ve hedefin yükseğinden kaç blok yukarıda uçsun |
| `travelAltMin` | -1000 | Yolculuk irtifası en az bu olsun (dağlıkta örn. 150) |
| `callOffset` | 5 | Çağıranın kaç blok yanına insin |
| `descendDist` | 15 | Hedefe kaç blok kala alçalmaya başlasın |
| `travelBrake` | 2.5 | Yolculuk sonunda fren gücü (m/s²); büyütürseniz daha geç yavaşlar |
| `travelClimb` | 5 | Yolculukta tırmanma hızı (m/s) |
| `travelYawRate` | 20 | Yolculukta en fazla dönüş hızı (derece/sn) |
| `travelDescent` | 3 | Hedefin üstünde alçalma hızı (m/s) |
| `followHeight` | 8 | Takipte (peşime) oyuncunun kaç blok üstünde dursun |
| `followDist` | 6 | Takipte oyuncudan kaç blok yanda dursun |
| `followArrive` | 3 | Takip noktasına bu kadar yaklaşınca durur |
| `followFar` | 48 | Oyuncu bundan uzaktaysa seyir irtifasında yaklaşır |
| `followTimeout` | 15 | Oyuncunun konumu bu kadar sn gelmezse havada bekler |
| `groundMin` | 5 | Aşağı bakan optik sensör yeri bundan yakın görürse yükselir (blok) |
| `obstDist` | 8 | Hareket yönündeki engele bundan fazla yaklaşmaz (blok) |
| `obstBrake` | 2 | Engel için fren hesabı (m/s²). Küçültürseniz daha erken yavaşlar |
| `obstClimb` | 10 | Engel göründükçe hedef irtifa sürekli bu kadar yukarıda tutulur |
| `useGeo` | true | Geo scanner varsa kullan (dünyayı gördüğü doğrulanınca) |
| `geoRadius` | 8 | Tarama yarıçapı. 8'den büyüğü enerji ister, en fazla 16 |
| `geoBelow` | 0 | Tarayıcının altında drone'un kaç bloğu var. Yer mesafesinden düşülür |
| `geoFoot` | 1 | Yer mesafesi için tarayıcının altındaki kare (1 = 3x3) |
| `geoWide` | 2 | Engel için gidilen yöndeki koridorun yarım genişliği |
| `geoUp` | 2 | Engel için tarayıcının bu kadar üstüne kadar bakılır |
| `obstSpeedCap` | true | Engel görünmese de sensör menzilinde durabileceği hızdan hızlı gitmez. `false`: sadece engel görünce yavaşlar (hızlı gider ama çarpabilir) |

## Uçuş kaydı (ayar yapmak için)

Uçarken **L**'ye basınca drone tüm değerlerini (irtifa, eğim, hızlar, pervane RPM'leri, kanat
açıları, kontrolcü hedefleri) saniyede 10 kez `/flightlog.csv` dosyasına yazar. Tekrar **L**
kaydı bitirir. Her yeni kayıt eskisinin üstüne yazar. Bilgisayar yeniden başlarsa aynı kayda
devam eder. Bilgisayarın diski küçüktür (~1 MB): disk dolmak üzereyken kayıt kendiliğinden
durur (~8 dakika). Kaydı aldıktan sonra `rm flightlog.csv` ile silin.

Dosya tek oyunculu dünyada şurada:
`.minecraft/saves/<dünya>/computercraft/computer/<drone bilgisayar ID>/flightlog.csv`
(bilgisayarın ID'si için drone bilgisayarında `id`).

## Sorun giderme

- **Engebeli/eğik yerde kalkarken ters dönüyor:** bu sürümde düzeltildi (yukarıdaki "Yamaçta kalkış").
  Hâlâ oluyorsa kargo bir kenara çok ağırdır: `drone ayar trimP 0` / `trimR 0` ile öğrenilmiş
  dengeyi sıfırlayın, kargoyu ortalayın veya önce düz bir yerde bir kez kalkıp asılı bekletin
  (denge öğrenilir). "Kalkış iptal: devriliyordu" yazarsa motorlar kesilmiştir.
- **Kalkışta bir köşe çöküyor / takla atıyor:** o köşenin pervanesi havayı yukarı itiyordur.
  `drone setup`'ı tekrar çalıştırıp doğru cevaplayın veya propeller bearing'in thrust yönünü (scroll ayarı) çevirin.
- **Pervaneler eğilmiyor:** swivel bearing'in kilit (locking) ayarını kontrol edin.
- **`peripherals` listesinde `ship_` adları yok / "Sensorlere ulasilamiyor":** controller'a modem değil düz kablo değiyor mu? (Controller'a takılan wired modem ağı controller'a bağlamaz, sadece controller'ı tek başına paylaşır.) Bilgisayardaki modem kırmızı mı? Drone monte edilmiş (uçan gemi) mi? Yerde controller hiçbir şeyi bağlamaz.
- **Pod "başka drone'a bağlı" diyor** (drone bilgisayarı değiştiyse): pod'da `pod reset`, sonra `drone setup`.
- **Kumanda bağlanmıyor:** iki tarafta da ender modem olsun; cep bilgisayarının ID'si setup'ta girilen listede olsun.
- **Drone beşik gibi öne-arkaya sallanıyor:** Uçuş ekranındaki `dongu` değerine bakın; 50–100 ms
  olmalı. Çok yüksekse (300+ ms) bilgisayar sensörleri yavaş okuyordur.
  Döngü hızlı ama yine de yavaşça (birkaç saniyede bir) sallanıyorsa: `drone ayar kdAtt 2` ve
  `drone ayar kiAtt 0.2`. Bu kez hızlı titremeye başlarsa `kdAtt`'ı geri düşürün (1.5).
  Olmazsa uçuş kaydını (L) alıp gönderin.
- **Drone ağır kargoda yavaş kalkıyor:** `hoverRPM` öğrenilene kadar normaldir; ilk uçuşta birkaç saniye bekleyin.

Not: Kod oyunda değil, basit bir fizik simülasyonunda ve sahte CC ortamında test edildi. İlk uçuşu
açık alanda, alçakta yapın; gerekirse `kpAtt/kdAtt` ayarlayın.
