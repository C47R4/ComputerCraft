# CepOS: cep bilgisayarı işletim sistemi

Gelişmiş **pocket computer** için küçük bir işletim sistemi. Eski tek dosyalık cep uygulamasının
(`personel_computer.lua`) yerini alır. Aynı özelliklerin hepsi burada da var, ama artık şu yapıda:

- **Servisler** arka planda hep çalışır, veriyi ve bağlantıları tutar ve diğer programlara bir API sunar.
- **Uygulamalar** ekrandır. Kendi verilerini tutmazlar, servisleri kullanırlar. Örneğin harita
  uygulaması konumunu konum servisinden (`gps`), turtle'ları madenci bağlantısından (`hive`), hedefi
  ortak hedef servisinden (`target`) alır.
- **Çekirdek** olay döngüsünü, uygulama yığınını, zamanlayıcıları, bildirimleri ve üst çubuğu yönetir.
  Bir uygulama ya da servis hata verirse sistem çökmez: hata kaydedilir, uygulama kapanır, servis
  "HATA" durumuna düşer ve SISTEM uygulamasından yeniden başlatılabilir.

## Kurulum

Gelişmiş pocket ve kablosuz modem gerekir. Uzak mesafe için **ender modem**, konum için GPS kulesi önerilir.

```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/cepos/install.lua
```

Başka bir daldan kurmak için dal adını sona ekleyin (örn. `... install.lua claude/cep-os`).
`hivemind/install.lua pocket` ve `drone/install.lua remote` de CepOS kurar.

- Kurulum önce bütün dosyaları indirir. Biri bile inmezse hiçbir şey değişmez.
- Eski verilerin hepsi korunur: harita kopyası (`/pmap`), konumlar (`/waypoints.db`) ve drone
  seçimi (`/remote.cfg`). Eski `/pocket_app.lua` silinir.
- **Güncelleme:** SISTEM uygulamasında `GUNCELLE` düğmesine iki kez bas. Kurulduğu daldan
  (`/cepos/dal.txt`) son sürümü indirip yeniden başlatır.

## Uygulamalar

Ana ekranda her uygulamanın altında, servislerden gelen kısa bir özet yazar (örn. "2/3 turtle, 1 uyarı").
`1`-`8` tuşları uygulamaları açar. En alt satırda oyun günü ve gece/gündüz yazar. Her ekranın üst çubuğunda geri düğmesi (`<`), başlık, uygulamanın
durumu ve oyun içi saat bulunur. Bildirimler de bu çubukta görünür (örn. yeni kritik madenci uyarısı);
dokununca kapanır.

| Uygulama | Ne yapar | Kullandığı servisler |
|---|---|---|
| `HARITA` | Kuş bakışı harita (üst = kuzey). Sen, turtle'lar, karakollar, drone ve kayıtlı konumlar. Dokunarak hedef seçilir, sürükleyerek kaydırılır. Boş bir hücreye dokununca `+KONUM` çıkar | mapdata, gps, hive, waypoints, drone, target |
| `PUSULA` | Hedefe yol tarifi: yön oku (yürüdükçe senin yönüne göre döner), mesafe, doğu/batı ve kuzey/güney ayrımı, kat farkı | target, gps, hive |
| `KONUMLAR` | Kayıtlı konumlar: liste (yakından uzağa), ayrıntı (yol tarifi, haritada göster, hedef yap), isim + renk + X/Y/Z formu ve `POZISYONUM` | waypoints, gps, target |
| `MADENCI TAKIP` | Hivemind ekipleri, turtle'lar ve uyarılar (salt okunur) | hive, gps, target |
| `DEPO DURUMU` | `storage_server.lua` doluluk bilgisi | storage |
| `DRONE` | Kargo dronu kumandası (çağır, peşime, eve, kalk/in, acil durdurma, elle kumanda) | drone, gps |
| `ISINLANMA` | `teleport/teleport.lua` bilgisayarındaki yerler. Dokununca yeri sıraya koyar; bütün kartlar barrel'dayken gider (tek sıra, son dokunulan kalır, `SIRAYI IPTAL ET` ile boşalır). Barrel'da olmayan yer gri, sıradaki turuncu, son ışınlanılan yer sarı. İlk açılışta cihazı kendisi bulur, `CIHAZ DEGISTIR` ile başkası seçilir | teleport |
| `SISTEM` | Cihaz bilgisi, servislerin durumu (dokununca yeniden başlar), hata kaydı, güncelleme, yeniden başlatma, kabuğa dönüş | hepsi |

Gizli bir yardımcı uygulama daha var: `HEDEF SEC`. Harita ve pusula bunu açar. Seçim ortak hedef
servisine yazılır, bu yüzden haritada seçtiğin hedef pusulada, ana ekranda ve madenci takipte de geçerlidir.
Hedef yeniden açılışta hatırlanır.

## Servisler

| Servis | Görev | Başlıca API |
|---|---|---|
| `net` | Modemleri açar, rednet mesajlarını protokole göre dağıtır, modem takılıp çıkarılınca kendini yeniler | `net.modem`, `net.on(protokol, fn)`, `net.send`, `net.broadcast` |
| `clock` | Oyun içi saat ve gün | `clock.text()`, `clock.day()`, `clock.night()` |
| `gps` | Konum (ayrı görevde çalışır, sistemi bekletmez), yürüme yönü | `gps.me`, `gps.pos(maxYaş)`, `gps.heading()`, olay `"gps"` |
| `hive` | Madenci kontrolcüsü bağlantısı. Durumu diske yazar, yeni uyarıları bildirir | `hive.data()`, `hive.connected()`, `hive.connText()`, `hive.ask(m)`, `hive.onMsg(tür, fn)` |
| `mapdata` | Haritanın yerel kopyası (`/pmap`) ve eşitlemesi. Harita açıkken sık, değilken seyrek eşitler | `mapdata.get(x,y,z)`, `mapdata.styles`, `mapdata.syncText()` |
| `waypoints` | Kayıtlı konumlar (`/waypoints.db`) | `waypoints.list`, `get`, `put`, `remove`, `sorted(konum)`, olay `"waypoints"` |
| `drone` | Drone bağlantısı (`kargo_drone` protokolü) | `drone.act(a)`, `drone.goTo(p)`, `drone.pos`, `drone.live()`, `drone.stream(açık)` |
| `target` | Bütün uygulamaların ortak hedefi | `target.set(h)`, `target.get()`, `target.pos()`, `target.label()`, `target.route()` |
| `storage` | Depo sunucularına doluluk sorar | `storage.refresh()`, `storage.replies` |
| `teleport` | Işınlanma bilgisayarı bağlantısı. Seçili cihaz `/teleport_cep.cfg`'de. Uygulama açıkken 10 sn'de bir liste sorar, arada bilgisayar değişiklikleri kendisi yollar | `teleport.state`, `teleport.refresh()`, `teleport.go(yer)`, `teleport.find()`, `teleport.pick(id, ad)` |

Hedef biçimleri: `{kind="turtle", id}`, `{kind="wp", id}`, `{kind="drone"}`, `{kind="pos", pos={x,y,z}, label}`.
`target.pos()` turtle'ı ve drone'u canlı izler.

`drone.goTo({x,y,z})` drone'u bir noktaya gönderir. Kayıtlı bir konuma otopilotla gitme gibi
özellikler bu iki servisi birleştirerek yazılabilir:
`OS.svc.drone.goTo(OS.svc.waypoints.get(id))`.

## Uygulama yazmak

`apps/` altına bir dosya koyun ve `kernel.lua`'daki `APP_LIST`'e adını ekleyin. Her dosya bir tanım döndürür.
Dosyalarda `OS` (çekirdek), `U` (yardımcılar, `lib/util.lua`) ve `UI` (ekran araçları, `lib/ui.lua`) hazır gelir.

```lua
local A = { name = "ORNEK", color = colors.purple, single = true, gpsFast = true }

-- Ana ekranda uygulamanın altında görünen özet
function A.summary() return OS.svc.clock.text(), colors.black end

function A.new(args)
  local self = {}
  function self.title() return "ORNEK", "sag yazi", colors.lime end   -- üst çubuk
  function self.draw()
    local L = UI.list("ornek")                    -- kaydırılabilir liste
    local me = OS.svc.gps.me
    L:row({ UI.T(" Sen: " .. U.key(me), colors.white) })
    L:button("HARITAYI AC", colors.cyan, function() OS.open("harita") end)
    L:draw(2, UI.H)
  end
  function self.event(ev) return false end      -- true: olayı ben işledim
  function self.back() return false end         -- true: iç ekrandan geri döndüm
  return self
end

return A
```

- `OS.open(id, args, sonuç_fn)` bir uygulama açar. `OS.finish(sonuç)` kapatır ve sonucu açan uygulamaya
  döndürür. Örneğin `OS.open("konumlar", {new = konum}, function(kayit) ... end)` ile yeni konum
  formu açılır, kaydedilen konum geri döner.
- `single = true` olan bir uygulama zaten açıksa, yenisi açılmaz, ona dönülür (`reopen(args)` çağrılır).
- `gpsFast = true`: uygulama öndeyken GPS saniyede iki kez ölçülür. `mapSync = true`: harita sık eşitlenir.
- Uygulama yaşam döngüsü: `new` → (`pause` / `resume`, üstüne başka uygulama açılıp kapanınca) → `close`.
- Diğer yardımcılar: `OS.notify(metin, renk)`, `OS.after(sn, fn)`, `OS.on(olay, fn)` / `OS.emit(olay, ...)`,
  `OS.log(metin, hata_mi)`, `UI.form(...)` (yazı ve sayı kutuları).

Servis yazmak da aynı biçimdedir: `services/` altına bir dosya koyun ve `SERVICE_LIST`'e ekleyin.
Tanımda isteğe bağlı olarak `start()`, `tick(şimdi)` (0.5 sn'de bir), `event(olay)` (her ham olay),
`loop()` (ayrı görev; `os.pullEvent` ile bekleyebilir), `stop()` ve `status()` bulunur.
Diğer programlar servise `OS.svc.<ad>` ile ulaşır.

## Dosyalar

| Dosya | İçerik |
|---|---|
| `boot.lua` | Açılış (`/startup.lua` bunu çalıştırır). Çekirdek çökerse hatayı gösterir |
| `kernel.lua` | Çekirdek |
| `lib/util.lua`, `lib/ui.lua` | Yardımcılar, ekran araçları (liste, form, düğmeler) |
| `services/*.lua` | Servisler |
| `apps/*.lua` | Uygulamalar |
| `install.lua` | Kurulum / güncelleme |
| `hata.log` | Hata kaydı (8 KB'ı geçince sıfırlanır) |
| `hedef.db`, `dal.txt` | Son hedef, kurulduğu dal |

## Test

`hivemind/tools/sim.lua` simülatörü gerçek kontrolcü, karakol ve turtle koduyla birlikte cep bilgisayarında
CepOS'u açar. Senaryo şunları dener: harita, hedef seçme, pusula, konum ekleme, madenci takip, kayıp turtle,
depo, sistem ve çevrimdışı harita. Ekran görüntüleri sim dizinine `screen_pocket_*.txt/html` olarak yazılır.

```
lua5.4 hivemind/tools/sim.lua hivemind /tmp/hmsim 1500
```

`cepos/test/` altında hızlı senaryo testleri (node + fengari), sözdizimi denetimi ve `lua5.4` yoksa
simi Python'daki lupa ile çalıştıran betik var (ayrıntılar: `cepos/test/README.md`). Yükleyici bu klasörü indirmez.
