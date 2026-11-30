# Aerofleet: Create Aeronautics araç filosu (CC:Tweaked)

Create Aeronautics ile yapılan uçan araçlara dünyada **iş** veren sistem. İki parçadan oluşur:

- **Ana sunucu** (`server.lua`): araçları, durakları ve rotaları tutar, iş kuyruğunu yönetir.
- **Cihaz yönetim sunucusu** (`device.lua`): her aracın üzerindeki bilgisayarda çalışır. Aracı uçurur,
  işi yürütür, durumunu bildirir. Yeniden başlatılırsa işe kaldığı yerden devam eder.

```
           [ Ana sunucu ]  <-- terminal komutlari + monitor
            /    |     \           (rednet, protokol "aerofleet")
   [drill-1] [tanker-1] [merdiven-1] ...   <-- her aracta device.lua
```

## Araç türleri (ön ayarlar)

| Ön ayar | Yetenek | Ne yapar |
|---|---|---|
| `drill`  | `drill`, `cargo` | Bir alanı ızgara halinde kazar. Dolunca depoya gidip boşaltır, kaldığı hücreden devam eder |
| `tanker` | `tanker` | Sıvı / yakıt taşır: rota duraklarında pompaları açıp kapatır (doldur/boşalt) |
| `cargo`  | `cargo`  | Eşya taşır (item vault): yükle/boşalt durakları |
| `ladder` | `deploy`, `ladder` | Hedefe gider, sırtındaki merdiveni açar, iş bitene/iptal edilene kadar yerinde durur |

Ön ayarlar sadece başlangıç noktası. Her araç `/aerofleet/vehicle.lua` dosyasıyla tanımlanır.

## İşler

| İş | Komut | Açıklama |
|---|---|---|
| Rota takip | `run <araç> route <rota> [tur]` | Duraklardan sırayla geçer, her durakta eylemleri yapar |
| Kazı | `run <araç> drill <x1> <z1> <x2> <z2> <üstY> <altY> [depo] [aralık]` | Alanı kazar |
| Konuma gitme | `run <araç> goto <durak \| x y z> [yön]` | Gidip askıda bekler |
| Alet açma | `run <araç> deploy <durak \| x y z> [kanal] [sn]` | Merdiven, köprü vb. |
| Eve dönüş | `recall <araç \| all>` | Mevcut işi keser, ev durağına döner |

`<araç>` yerine `@yetenek` yazarsanız iş, o yeteneğe sahip **en yakın boş araca** verilir
(ör. `run @drill drill ...`). Sadece `@` her araç demektir. Araç meşgulse iş kuyrukta bekler.

### Yeni iş eklemek

`jobs/` klasörüne bir dosya ekleyip `jobs/init.lua`'daki listeye (ve `install.lua`'ya) yazmanız yeterli.
Her iş dosyası iki fonksiyon içerir: sunucuda komutu ayrıştıran `parse` ve araçta işi yapan `run`:

```lua
return {
  name = "devriye", needs = nil, help = "devriye <durak> <durak>",
  parse = function(args, S)            -- SUNUCUDA
    local a, i = S.point(args, 1); if not a then return nil, i end
    local b = S.point(args, i);    if not b then return nil, "ikinci durak?" end
    return { a = a, b = b }
  end,
  run = function(ctx, p)               -- ARAÇTA
    while true do ctx.flyTo(p.a); ctx.wait(5); ctx.flyTo(p.b); ctx.wait(5) end
  end,
}
```

`ctx` API'si: `flyTo(konum, opts)`, `hold(konum, koşulFn, süre)`, `wait(sn)`, `channel(ad, değer)`,
`level("cargo"|"fuel")`, `pos()`, `status(metin)`, `log(metin)`, `doActions(konum, eylemler)`,
`ensureFuel()`, `state` + `save()` (ilerleme kaydı, yeniden başlatmada geri gelir), `onCleanup(fn)`.

## Duraklar ve rotalar

```
stop add hangar 100 70 -40          durak ekle (x y z [yön])
stop here maden1 drill-1            aracın şu anki konumunu durak yap
stop act depo unload 0.05           durağın varsayılan eylemleri (kazı deposu / yakıt durağı)
set drill-1 home hangar             ev durağı (recall)
set tanker-1 refuel yakit           yakıt durağı (yakıt azalınca otomatik gider)

route new seferA loop               döngüsel rota (once = tek sefer)
route add seferA rafineri load 0.95
route add seferA ussu unload 0.02 , wait 5
route show seferA
run tanker-1 route seferA           (tur verilmezse döngüsel rota sonsuz döner)
```

Durak eylemleri (virgülle birden fazla):

| Eylem | Anlamı |
|---|---|
| `wait <sn>` | bekle |
| `load [doluluk] [kanal] [sn]` | kanalı aç, kargo ≥ doluluk olana kadar bekle (vars. 0.95, `load`, 600 sn) |
| `unload [doluluk] [kanal] [sn]` | kanalı aç, kargo ≤ doluluk olana kadar bekle (vars. 0.02, `unload`) |
| `refuel [kanal]` | yakıt dolana kadar bekle |
| `set <kanal> <değer>` | bir kanalı ayarla (ör. `set ladder 1`) |

Araçta o kanal yoksa sadece doluluk şartı beklenir. Böylece yükleme işini durak tarafındaki bir sistem
(ör. hivemind istasyonu, huni, pompa) yapabilir.

Diğer komutlar: `list`, `info <araç>`, `jobs`, `cancel <id>`, `estop` (tüm araçlar işi bırakıp
yerinde durur), `log`. Sunucuya monitör bağlarsanız canlı tablo gösterir.

## Kurulum

1. Dünyada **GPS kuleleri** olmalı (CC:Tweaked'in standart `gps host` kurulumu, en az 4 bilgisayar).
2. Ana sunucu (kablosuz/ender modemli bilgisayar):
   ```
   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/aerofleet/install.lua server
   ```
3. Her araç: araca bilgisayar + kablosuz modem koyun:
   ```
   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/aerofleet/install.lua device drill drill-1
   ```
   Sonra `probe` ile peripheral isimlerine bakın, `edit /aerofleet/vehicle.lua` ile kanalları ayarlayın,
   `reboot`.
4. Aracın terminalinde `calib` çalıştırın: her hareket kanalını kısa süre sürer ve aracın doğru yöne
   gidip gitmediğini söyler. Ters giden kanala `invert = true` yazın.

## Aracı bağlamak: kanallar

Uçuş kontrolcüsü aracı 4 soyut kanalla sürer: `thrust` (ileri/geri), `yaw` (+ = sağa dön), `lift`
(yüksel/alçal), `strafe` (isteğe bağlı, yana kayma). Her kanal −1..1 değer alır. Aletler (`drill`,
`ladder`, `load`, `unload`, `refuel`, istediğiniz başka bir ad) aynı şekilde tanımlanır.

| Tip | Örnek | Kullanım |
|---|---|---|
| `rsc` | `{ type="rsc", peripheral="Create_RotationSpeedController_0", max=128 }` | Create Rotation Speed Controller → pervane/motor hızı |
| `rs` | `{ type="rs", side="left", neg="right" }` | Analog redstone (+ bir yüze, − diğer yüze), `relay=` ile redstone relay |
| `bundled` | `{ type="bundled", side="back", color=colors.red }` | Bundled kablo |
| `call` | `{ type="call", peripheral="x", method="setThrust", center=0, range=1 }` | Herhangi bir peripheral metodu (ör. Create: Avionics setter'ları) |
| `multi` | `{ type="multi", list={ ..., ... } }` | Aynı komutu birden çok çıkışa yazar (ör. iki pervane ters yönde = yaw) |

Hiçbir mod API'sine bağımlı değil. Create: Avionics gibi bir eklenti kullanıyorsanız `probe <isim>` ile
metod adlarını görün ve `call` kanalı olarak yazın.

### Konum ve yön

Konum GPS'ten okunur. **Yön** için üç seçenek var:

| Kaynak | Ayar | Not |
|---|---|---|
| **gps2 (önerilen)** | `heading = { type="gps2", beacon=<id> }` | Aracın **burnuna** 2. bilgisayar + modem koyup `install.lua beacon <ana id>` kurun. Yön = kıç→burun vektörü. Ek mod gerekmez, iki bilgisayar arası ≥4-5 blok olmalı |
| peripheral | `{ type="call", ... }` ya da `{ type="quat", ... }` | Yön/quaternion veren bir peripheral (ör. Avionics) |
| motion | `{ type="motion" }` | Yön hareketten tahmin edilir. Uzun yolculuklarda iş görür ama **hassas yanaşma zayıftır**; kazı ve merdiven için önerilmez |

Simülasyon testlerinde rota, kazı ve geri çağırma `gps2` ile ve yön peripheral'ıyla hatasız tamamlandı.
`motion` modunda rota tamamlandı ama kazının 3 bloklık hücre geçişlerinde araç takıldı.

### Uçuş ayarları

`lib/config.lua` → `flight` (araç başına `vehicle.lua` içinde `flight = {...}` ile ezilir):
`cruiseY` (duraklar arası seyir yüksekliği), `maxSpeed`, `arriveDist`, `hoverLift` (askıda kalmak için
gereken sabit lift), kazançlar `kThrust/kLift/kYaw`, `stuckTime` (ilerleme yoksa iş "sıkıştı" hatasıyla biter).

## Bilinen sınırlar / sonraki adımlar

- Çarpışma önleme yok: araçlar seyir yüksekliğinde düz çizgide uçar. Farklı araçlara farklı `cruiseY` verin.
- Durak tarafında aktarım (pompa/huni) araç kanallarıyla ya da durağın kendi sistemiyle yapılır;
  ayrı bir "durak sunucusu" henüz yok.
- Gerçek Create Aeronautics fiziğinde PID kazançlarının araca göre ayarlanması gerekecek (`calib` + `flight`).
