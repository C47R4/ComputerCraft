# CLAUDE.md: bu repoda çalışacak bir sonraki Claude oturumu için notlar

Bu dosya kullanıcı için değil, **bir sonraki Claude oturumu** için yazıldı. Repoda neyin nerede olduğunu,
nasıl test edildiğini, kullanıcıyla nasıl çalışıldığını ve önceki oturumlarda öğrenilen tuzakları
toplar. Kullanıcıya yönelik belgeler her klasörün `README.md`'sidir (Türkçe). Bir şeyi değiştirince
ilgili README'yi ve gerekiyorsa bu dosyayı da güncelle.

---

## 1. Kullanıcı ve çalışma biçimi

- Kullanıcı **Türkçe** yazar, çoğu zaman Türkçe karaktersiz ve kısa ("maine ekle", "fotosunu atar msn").
  Cevaplar Türkçe olmalı.
- Oyun ortamı: Minecraft 1.21.1, NeoForge, CC:Tweaked. Ayrıca Create (6+), Create Aeronautics / Create:
  Avionics, Create: New Age, Advanced Peripherals (Chunky Turtle, chatBox), CC: Sable ve kişisel
  CC Redstone Link Bridge modu (`mods/`). Kullanıcı bu programları gerçek dünyasında kullanıyor.
- **"maine ekle"** şu demek: geliştirme dalından PR aç ve main'e birleştir. Önceki PR'lar ancak
  kullanıcı bunu açıkça istediğinde açılıp birleştirildi. `gh pr` çalışmaz, REST ile yapılır:
  - Açmak: `gh api repos/C47R4/ComputerCraft/pulls -f title=... -f head=<dal> -f base=main -f body=...`
  - Birleştirmek: `gh api -X PUT repos/C47R4/ComputerCraft/pulls/<n>/merge`
  - Kullanıcı istemeden PR açma, main'e doğrudan push etme.
- Kullanıcı "farklı bir dalda" derse oturumun verdiği dal yerine yeni bir `claude/<konu>` dalı aç
  (CepOS için `claude/cep-os` böyle açıldı).
- Kullanıcı sık sık **ekran görüntüsü** ister ("fotosunu atar mısın"). Oyunda çalıştırılamıyoruz; ekran
  görüntüsü simülatörün `screen_*.html` çıktılarından Playwright ile çekilir (bkz. §8.4).
- Kullanıcı tasarımı çoğu zaman bize bırakır ("sen kendi bildiğin gibi yap"). Yine de kurulu
  dünyadaki verilerini bozma: dosya biçimlerini ve dosya adlarını koru, gerekirse eski biçimi okuyup
  dönüştür.
- **Dürüstlük:** Kod oyunda hiç çalıştırılmadı. Yalnızca sahte CC ortamında ve simülatörde test edildi;
  bunu her raporda açıkça söyle. Bir keresinde `luac` yokken "sözdizimi hatası yok" denildi ve yanlış
  çıktı. Doğrulamadığın şeyi doğrulanmış gibi yazma.
- Commit mesajları Türkçe, ASCII ve kısa olsun (ör. `Harita ust cubuguna oyun ici saat`). Commit'e
  oturumun verdiği attribution satırlarını ekle. Kod, commit ve PR'a model adı yazma.

## 2. Kod yazım kuralları (repo geneli)

- Dil Lua (CC:Tweaked'te Lua 5.2 tabanlı, 5.3 özellikleri kısmen var: `//`, `~`, `&` kullanılabilir;
  sim Lua 5.4 ile koşar). Yazdığın kod üç ortamda da çalışmalı: CC, Lua 5.4 (sim) ve fengari / Lua 5.3
  (harness).
- **Ekrana giden her metin ASCII olmalı.** CC fontunda ş, ğ, ı, ö, ü, ç yok. Kod yorumları da ASCII
  Türkçe yazılır (`kontrolcu`, `gorev`). README'ler normal Türkçe karakterle yazılır.
- Renk için `colors.*`, hızlı çizim için `term.blit`. Advanced pocket ekranı **26x20** karakterdir.
  Monitör panelinin boyutu değişkendir.
- Diskte tablo saklamak için `textutils.serialize` / `unserialize` kullanılır. Önce geçici dosyaya
  yazıp sonra taşımak tercih edilir. Disk küçüktür (~1 MB).
- Ağ: `rednet` ve protokol adlarıyla (§4). Uzun mesafe için ender modem varsayılır.
- Kurulum her zaman `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/<dal>/<x>/install.lua <rol> [dal]`
  biçimindedir. Yükleyiciler önce bütün dosyaları indirir; biri bile inmezse hiçbir şeyi değiştirmez.
- Lua desenlerinde `%g` kullanma (CC'de güvenilir değil); yerine `[%w%p ]` yaz.

## 3. Repo haritası

| Yol | Cihaz | Ne |
|---|---|---|
| `hivemind/` | kontrolcü bilgisayar + monitör, turtle'lar, karakol bilgisayarı | Sürü halinde maden kazan turtle sistemi. En büyük alt sistem. `hivemind/README.md` |
| `hivemind/controller.lua` | kontrolcü | Ana program + terminal komutları. `lib/panel.lua` monitör arayüzü, `lib/viewsrv.lua` cep için salt okunur sunucu, `lib/watch.lua` uyarılar, `lib/score.lua` sefer raporu, `lib/render3d.lua` 3B ASCII |
| `hivemind/agent.lua` | turtle (miner/loader) | Turtle ajanı. Kalp atışında `ver = 5` gönderir. Kontrolcü `update github` ile ajan dosyalarını GitHub main'den indirip turtle'lara dağıtır |
| `hivemind/lib/unit.lua`, `swarm.lua` | kontrolcü | Solo/grup beyni (formasyon, damar, loader zinciri), sürü katmanları |
| `hivemind/lib/nav.lua`, `astar.lua`, `map.lua`, `blocks.lua`, `outpost.lua`, `sched.lua`, `net.lua`, `util.lua`, `config.lua` | ortak | Yardımcılar. Kullanıcı ayarları `/hivemind/local.lua` dosyasına yazılır, güncelleme onları ezmez |
| `hivemind/station.lua` | karakol bilgisayarı | Yakıt ve boşaltma noktaları, sandıklar arası taşıma |
| `hivemind/tools/sim.lua` | oyun dışı | **Çok bilgisayarlı CC simülatörü** (§8.2) |
| `cepos/` | pocket computer | **CepOS**: telefonun işletim sistemi (§5). `cepos/README.md` |
| `cepos/test/` | oyun dışı | CepOS harness testleri ve sim çalıştırıcısı (§8). Yükleyici bunları indirmez |
| `drone/drone.lua` | drone gemisindeki bilgisayar | Tilt-rotor kargo drone uçuş kontrolü (~1600 satır). `drone/README.md` |
| `drone/pod.lua` | kanat üstündeki küçük bilgisayarlar | Pervane motorunu sürer (`kargo_drone_pod`) |
| `drone/remote.lua` | pocket (eski) | Eski tek ekran kumanda. Artık `install.lua remote_basit` ile kurulur; `remote` rolü CepOS kurar |
| `arac/arac.lua` | gemi bilgisayarı | 16 Redstone Link'li "+" thruster gemisi; `arac kumanda <id>` ile cepten sürülür. `arac/README.md` |
| `mods/ccredstonelinkbridge/` | Minecraft modu (Java) | CC Redstone Link Bridge'in kişisel çatalı: kalıcı sinyal, `setSignals`, `setWatchdog`. Derlenmiş jar `dist/` içinde. Gradle ve gametest var |
| `storage_server.lua` | depo bilgisayarı | `storage_data_ping` sorgusuna redstone relay'den okunan doluluk yüzdeleriyle cevap verir |
| `cropfarm.lua`, `sugarcane.lua`, `miner.lua`, `nether_miner.lua` | çeşitli | Kullanıcının eski/küçük programları (bazı yorumları kullanıcı yazmış). Dokunma, istenmedikçe |
| `personel_computer.lua` | pocket (eski) | **Yalnızca main'de** duruyor. Eski tek dosyalık cep uygulaması (saat ve waypoint özellikleri PR #2/#3 ile eklendi). `claude/cep-os` dalında silindi, yerine CepOS geldi |

## 4. Ağ protokolleri (rednet)

| Protokol | Kim ↔ kim | Mesajlar |
|---|---|---|
| `hivemind` | kontrolcü ↔ turtle/karakol | İç protokol (`hivemind/lib/net.lua`). **Cep bu protokole asla mesaj göndermez** |
| `hivemind_view` | cep → kontrolcü (`lib/viewsrv.lua`, `V.VER = 2`) | `v_hello` → `{id, ver}`; `v_status{rid}` → `{teams, turtles, alerts, outposts}`; `v_index{rid, since, styles}` → `{list={{k,s}}, now, styles}`; `v_chunk{rid, cx, cz, since}` → `{k, stamp, pal, layers={[y]=RLE}}`. Salt okunur, cevap yalnızca soran cihaza gider |
| `kargo_drone` | cep ↔ drone | `find` → `here{name}`; `cmd{fwd,side,up,yaw,winch}` (drone 1 sn içinde yenisi gelmezse sıfırlar); `act{a=arm/kill/auto/home/sethome/log/call/follow/fpos, x,y,z}`; drone, son 5 sn'de konuşan kumandalara 4 Hz `tel{...pos, alt, mode, goal}` yollar. `kill` için 1.5 sn içinde iki kez gerekir. Drone, setup'ta girilen kumanda ID'leri listesine bakar |
| `kargo_drone_pod` | drone → pod | `ping`/`pong`, `bind{corner}`, `spd{v}` |
| `storage_data_ping` | cep → depo sunucusu | Broadcast; cevap `{ {name, value=%}, ... }` |
| `arac`, `arac_durum` | cep (`arac kumanda`) ↔ gemi | Tuş durumu / ekran satırları |

## 5. CepOS (`cepos/`): mimari

Dal: `claude/cep-os`. **Main'e henüz birleştirilmedi** (kullanıcının onayını bekliyor). Kurulum:
`wget run .../claude/cep-os/cepos/install.lua claude/cep-os`. `hivemind/install.lua pocket [dal]` ve
`drone/install.lua remote [dal]` de `cepos/install.lua`'yı indirip `fn(BRANCH)` ile çalıştırır.

### 5.1 Katmanlar

```
boot.lua      /startup.lua bunu çalıştırır. kernel.lua'yı yükler, pcall(OS.run). Hata olursa panik ekranı gösterir ve hata.log'a yazar
kernel.lua    olay döngüsü, servis coroutine'leri, uygulama yığını, zamanlayıcılar, olay yolu, toast, üst çubuk, hata yalıtımı
lib/util.lua  U: now, dur, num, fit, padr, center, wrap, key, short, readTable, writeTable, angleOf, sectorOf, route, routeShort...
lib/ui.lua    UI: W/H, text, area(x1,y1,x2,y2,fn,extra), btn, bar, bigBtn, list(key), form(fields), T/B, listKey...
services/*    hep çalışan veri/bağlantı katmanı; OS.svc.<ad>
apps/*        ekranlar; veriyi servislerden alır, kendi kalıcı verisini tutmaz
```

Modüller `OS.loadRel(rel, ...)` ile `load(src, "@"..rel, "t", ENV)` biçiminde yüklenir.
`ENV = {OS, U, UI}` ve `__index = _ENV`. Yeni bir servis eklemek için dosyayı koy, `kernel.lua`'daki
`SERVICE_LIST`'e ve `install.lua`'daki `FILES`'a ekle. Uygulama için de aynısı: `APP_LIST` ve `FILES`.
Sıra önemlidir: servisler listedeki sırayla başlar (`net` ilk).

### 5.2 Çekirdek API (özet; ayrıntı `cepos/README.md` ve `kernel.lua`'nın başında)

- `OS.log(msg, isErr)` bellekte 60 kayıt tutar. Hatalar `/cepos/hata.log` dosyasına da yazılır (8 KB'ta sıfırlanır).
- `OS.on/emit(topic, ...)`, `OS.after(sn, fn)` → id, `OS.cancel(id)`, `OS.redraw()`, `OS.notify(text, col, secs)`.
- `OS.svc[name]`, `OS.services` (`{name, def, co, filter, err}`), `OS.restartService(name)`, `OS.serviceStatus(s)`.
- Servis tanımında şunlar bulunabilir: `start()`, `tick(now)` (0.5 sn), `event(ev)` (her ham olay),
  `loop()` (kendi coroutine'i, `os.pullEvent` filtresiyle uyanır), `stop()`, `status()` → metin, renk.
- Uygulama yığını:
  - `OS.open(id, args, onResult)`. Yığın en fazla 10 uygulama tutar. Öndeki uygulamaya `pause` çağrılır.
  - `single = true` olan uygulama zaten açıksa yeni kopya açılmaz. Onun üstündekiler kapatılır ve
    `reopen(args)` çağrılır. Bu yüzden "<" ile geri gelmek beklenenden az adım sürebilir; sim senaryosundaki
    `"<"` sayıları buna göre ayarlandı.
  - `OS.close(result, quiet)` (= `OS.finish`) önce `onResult(result)`, sonra alttakinin `resume`'unu çağırır.
  - Diğerleri: `OS.back()`, `OS.home()`, `OS.quit()`, `OS.isOpen(id)`, `OS.fg()`, `OS.fgDef()`.
- Uygulama tanımı:
  - Alanlar: `{ name, color, single, gpsFast, mapSync, hidden?, summary() }`.
  - `new(args)` şu metotları taşıyan bir nesne döndürür: `title()` → sol metin, sağ metin, renk;
    `draw()`, `event(ev)` → true = işlendi, `back()` → true = iç ekrandan geri dönüldü,
    `pause/resume/close/reopen`.
- Girdi sırası: önce uygulamanın `event`'i. İşlemezse çekirdek sırayla UI düğme isabetine, liste
  kaydırma/sürüklemeye, `UI.listKey`'e bakar. Backspace → `OS.back()`.
- Üst çubuk: "<" geri, başlık, uygulamanın sağ metni, en sağda oyun saati. Toast başlığın yerine çıkar;
  dokununca kapanır.
- **Hata yalıtımı:** Uygulama çökerse yığından atılır, toast çıkar ve log yazılır. Servis çökerse `err`
  alır, SISTEM uygulamasında "HATA" görünür, dokununca yeniden başlar. Çekirdek çökerse `boot.lua`
  panik ekranını gösterir (Enter yeniden başlatır, başka tuş kabuğa düşer).

### 5.3 Servisler

| Servis | Ne yapar / önemli ayrıntı |
|---|---|
| `net` | `modem`, `on(proto, fn)` (fn true dönerse ekran yeniden çizilir), `send`, `broadcast`. Modem takılıp çıkarılmasını izler. Modem yoksa sistem yine açılır |
| `clock` | `time()`, `day()`, `night()` (saat ≥19 veya <5), `text()` |
| `gps` | `me`, `at`, `pos(maxAge=10)`, `heading()` (yürüyüş yönü; durunca 30 sn korunur). `loop()` öndeki uygulama `gpsFast` ise ya da drone takipteyse 0.5 sn'de bir, değilse seyrek ölçer. `"gps"` olayını yayar |
| `hive` | Kontrolcüyü bulur ve bağlantıyı tutar (`connected`, `connText`, `absent`): bulamazsa 15 sn'de bir arar. Döndürdükleri: `data` (son `v_status`), `turtle(id)`, `onMsg(t, fn)`, `ask`, `summary()` → on, tot, n, worst. `/pmap/status.db`'ye kaydeder. **İlk gelen durum yalnızca "görüldü" kümesini doldurur**; sonraki yeni crit/warn uyarıları toast olur |
| `mapdata` | Haritanın yerel kopyası `/pmap`'te durur (chunk katmanları RLE). `get(x,y,z)`, `styles`, `count`, `setCenter`, `syncText`, `wantCount`. Öndeki uygulama `mapSync` ise 2 sn'de bir, değilse 6 sn'de bir eşitler. Disk dolarken en uzak chunk'ları siler |
| `waypoints` | `/waypoints.db` (eski uygulamayla aynı dosya). `COLORS` (12 renk), `NAME_MAX = 16`, `list`, `get`, `pos`, `put` → w, ok, `remove`, `sorted(from)`, `nextColor`. `"waypoints"` olayını yayar |
| `target` | Bütün uygulamaların ortak hedefi, `cepos/hedef.db`'de saklanır. Biçimler: `{kind="turtle",id}`, `{kind="wp",id}`, `{kind="drone"}`, `{kind="pos",pos,label}`. `pos()` canlı izler. `label()`, `route()`. Hedef olan waypoint silinince hedef de temizlenir |
| `drone` | `/remote.cfg` (eski `remote.lua` ile aynı dosya). `live()`, `tel`, `pos`, `act(a)`, `goTo(p)`, `find`, `pick`, `setAxes`, `stream(on)`. Elle kumandada `cmd` 0.15 sn'de bir gönderilir (`OS.after` ile yeniden kurulur). Takipte `fpos` saniyede bir gider. `lastPos` 30 sn'de bir kaydedilir |
| `storage` | `refresh()`, `replies` (yalnızca tablo olan cevaplar alınır), `sentAt` |

### 5.4 Uygulamalar

Ana ekrandaki kısayollar 1–7: HARITA, PUSULA, KONUMLAR, MADENCI, DEPO, DRONE, SISTEM. `hedef` gizli bir
uygulamadır; yalnızca başka uygulamalardan açılır.

- **home:** Her uygulama için iki satırlık renkli blok: etiket ve `summary()`. Altta "GUN n GUNDUZ/GECE" yazar.
- **harita:** `single`, `gpsFast`, `mapSync`. Görünüm durumu modül düzeyindeki `M` tablosunda durur
  (uygulama kapanıp açılınca korunur).
  - Turtle'a dokunmak onu seçer; ikinci dokunuş `madenci{turtle=id}` açar.
  - Waypoint'e ikinci dokunuş `konumlar{edit}` açar. Drone'a ikinci dokunuş `drone` açar.
  - Boş hücreye dokununca `+KONUM` çıkar: `konumlar{new=pos}` açılır, sonuç `target.set`'e gider.
  - Düğmeler: `- y +`, `x1/2/4`, `BEN`, `HEDEF`, `YOL`.
- **pusula:** Yol tarifi ekranı. Altta HARITA, HEDEF ve (hedef waypoint ise) DUZENLE düğmeleri var.
- **konumlar:** Üç ekranı var: liste, ayrıntı, form.
  - `args.new` / `args.edit` ile açılırsa "direct" mod: form kaydedince `OS.finish(kayit)` ile döner.
  - Form: `POZISYONUM` kutuları doldurur ve odağı Y'ye taşır. `-`/`+` ile ince ayar yapılır.
    `SIL` 2 sn içinde iki dokunuş ister. Son kutuda Enter kaydeder.
- **hedef:** Liste: HEDEFI KALDIR, KONUMLARIM, + YENI KONUM, waypoint'ler, drone, turtle'lar (yakınlık
  sırasıyla), karakollar, uyarı noktaları. Seçim `target.set` + `OS.finish` yapar.
- **madenci:** Eski hive sayfalarından regex ile dönüştürüldü. Sekmeler EKIP / HARITA / LISTE / `!`.
  İç sayfa yığını vardır, `back()` bir sayfa geri gider.
- **depo:** Açılışta `storage.refresh()`, `r` yeniler.
- **drone:** Üç ekranı var: main, more (DIGER), find.
  - Ekran açılınca / devam edince `stream(true)`, kapanınca / durunca `stream(false)`.
  - Basılı tutulan düğmeler `UI.area(..., {hold=k})` ile yapılır.
  - Klavye kısayolu yalnızca ekranda görünen düğmeler için çalışır.
- **sistem:** Cihaz bilgisi, `dal.txt`, disk, çalışma süresi ve servisler (dokununca yeniden başlar).
  Diğerleri: KAYIT, GUNCELLE (iki dokunuş; `install.lua`'yı kendi dalından indirip çalıştırır),
  YENIDEN BASLAT, KABUGA DON.

### 5.5 Cihazdaki dosyalar

`/startup.lua` (`shell.run("/cepos/boot.lua")`), `/cepos/*`, `/cepos/dal.txt`, `/cepos/hata.log`,
`/cepos/hedef.db`, `/pmap/*` (harita + `status.db`), `/waypoints.db`, `/remote.cfg`. Kurulum
`/pocket_app.lua`'yı (eski uygulama) siler ve yeniden başlatır.

### 5.6 Açık işler / fikirler

- Drone'u kayıtlı konuma otopilotla gönderme: altyapı hazır
  (`OS.svc.drone.goTo(OS.svc.waypoints.get(id))`, drone tarafında `act{a="call", x,y,z}`) ama arayüzde
  düğme yok. Kullanıcı bunu "ileride" istediğini söyledi.
- `arac` gemisi CepOS'a uygulama olarak eklenmedi (hâlâ `arac kumanda <id>` ile ayrı program).

## 6. Hivemind: bilmen gerekenler

- Kontrolcü her şeyi hesaplar; turtle'lar ajan olarak komut uygular ve her adımda gördüklerini bildirir.
- Kademeler: solo / grup (lider + M loader + kollar L1-3, R1-3 + S1-S2) / sürü (üst üste katmanlar).
  Asıl kullanım otomatik kazıdır: ekip karakola bağlanır, `BASLAT` ile kat kat yılan desenli kare kazar.
- Harita kontrolcüde `/hivemap/<cx>_<cz>.dat` dosyalarında, sıkıştırılmış ikili biçimde durur. Cep yalnızca
  değişen chunk katmanlarını `hivemind_view` üzerinden çeker.
- Ayarlar: varsayılanlar `lib/config.lua`'da, kullanıcı değişiklikleri `/hivemind/local.lua`'da. Ekip
  ayarları `set <ad> <anahtar> <deger>` ile verilir.
- Ajan güncellemesi uzaktan yapılır (`update github [id]`, kaynak: main). Ajan sürümünü değiştirirsen
  kontrolcünün "eski ajan" uyarısına bak.
- Çok büyük dosyalar: `lib/unit.lua` (~2000 satır), `controller.lua` (~2000), `lib/panel.lua` (~1700).
  Değiştirmeden önce ilgili bölümü okuyup simle doğrula. Kazı sonuçları değişmemeli (§8.2).

## 7. Drone ve araç: bilmen gerekenler

- `drone.lua` denge (gimbal), irtifa, hız (velocity sensör), dönüş, yolculuk ("travel": call/home/follow),
  otopilot (navigation table), vinç ve uçuş kaydı işlerini yapar. Ayarlar `/drone.cfg`'de; öğrenilen
  değerler (`hoverRPM`, `yawSign`, `dragK`, `trimP/R`) güncellemede korunur.
- Gemideki bilgisayar uzak bir "plot" koordinatında durduğu için normal GPS yanlış sonuç verir. Konum
  için sırayla CC: Sable, Astrocompass, sonra irtifa sensörüyle doğrulanmış GPS denenir.
- `drone.lua` uçarken `terminate` ile kapanmaz; hatalar `/drone.err` dosyasına yazılır ve kontrol devam eder.
- `arac.lua` 16 Redstone Link ile thruster sürer. Kişisel bridge modunu kendisi algılar (`setSignals` +
  1 sn watchdog). Ayarlar `/arac.cfg`'de.
- Mod (`mods/ccredstonelinkbridge`): Java, NeoForge. Derlemek için `gradle build`. Gametest kurulumu
  README'de anlatılıyor. Bu konteynerde denenmedi.

## 8. Test ve doğrulama (oyun yok; şunlar var)

Konteynerde `lua`, `lua5.4` ve `luac` **yok**. Ortamı her oturumda yeniden kur:

```bash
npm i --prefix /tmp/ccnode fengari luaparse
export NODE_PATH=/tmp/ccnode/node_modules
pip install lupa
```

Scratchpad dizini oturumlar arasında kaybolur. Kalıcı olması gereken test kodu repoda durur (`cepos/test/`).

### 8.1 Sözdizimi

```bash
node cepos/test/syntax.js .
```

Bütün `.lua` dosyalarını luaparse ile Lua 5.3 olarak denetler. Beklenen çıktı: `sozdizimi OK`.

### 8.2 Gerçek simülatör (en önemli test)

```bash
python3 cepos/test/sim_lupa.py hivemind/tools/sim.lua hivemind /tmp/hmsim 1500 > /tmp/hmsim.log 2>&1
```

- Yaklaşık 1 dakika sürer.
- `sim_lupa.py`, lupa (Lua 5.4) içinde sim.lua'yı çalıştırır. lupa'da `io.popen` yok; bu yüzden
  `SIM_LISTDIR` Python'dan verilir. Gerçek `lua5.4` kuruluysa doğrudan `lua5.4 hivemind/tools/sim.lua ...`
  da olur.
- Sim gerçek `controller.lua`, `station.lua`, `agent.lua`'yı ve cepte gerçek CepOS'u (`opts.cepos`)
  çalıştırır.
- Sanal dünyada şunları dener: 1 solo + 2 gruplu sürünün otomatik kazısı, kaybolan turtle, monitör
  dokunuşları, cep dokunuşları (`pseq(t, {"etiket", "@x,y", "drag:..", "type:metin"})`), t=1440'ta
  kontrolcünün dondurulup `pocket2`'nin aynı diskle açılması.
- Ekranlar `screen_pocket_NN_*.txt/html` olarak yazılır.
- Sim CC'den farklı olarak `os.time` = `(6+NOW/50)%24` ve `os.day` sağlar.
- Mevcut temiz çalışmanın referans değerleri (bunlardan sapma bir şeyi bozmuşsun demektir):
  - `POCKET TOUCH FAILED` satırı **0**.
  - `TOUCH FAILED 'KAPAT'` satırı **4**. Bunlar monitör paneline ait ve eskiden beri var; CepOS ile ilgisi yok.
  - `ores mined: 9`, `karakola birakilan: ... diamond=4 redstone=5`.
  - `cep bilgisayarinin gonderdigi mesajlar: hivemind_view->broadcast=20 hivemind_view->ctl=1782 storage_data_ping->broadcast=1`.
    Eski uygulamada `ctl` 2650 idi.
  - Cep ekranlarında `ERROR` / Lua traceback yok.
- Cep senaryosunu değiştirirken `single` uygulamaların yığını kısalttığını unutma (§5.2).

### 8.3 CepOS harness (hızlı birim senaryoları)

```bash
node cepos/test/run.js cepos/test/o6.lua
```

- `prelude.lua` sahte CC API'lerini kurar: 26x20 `term`, bellek içi `fs`, `os.epoch/time/day`,
  zamanlayıcılar, `keys`, `colors`, `rednet`/`gps`.
- Test dosyası `SCRIPT` olay listesini doldurur: `{"tick",n}` (n × 0.5 sn), `{"mouse_click",1,x,y}`,
  `{"char",c}`, `{"key",keys.x}`, `{"dump","etiket"}` (ekranı yazdırır), `{"lua",fn}`.
- Kontrolcü cevapları testin içinde `rednet.send` taklidiyle (`SENT`) ve elle kurulan `v_status` tablolarıyla verilir.
- Senaryolar:
  - `o1`: açılış, harita, sistem
  - `o2`: bağlantı, kritik uyarı toast'u, madenci ekipleri
  - `o3`: haritada turtle seçimi, madenciye geçiş
  - `o4`: madenci → pusula → harita → geri
  - `o5`: liste, kayıp turtle, yol tarifi
  - `o6`: konum oluşturma, ayrıntı, pusula, hedeften yeni konum (Enter ile)
  - `o7`: hedef kaldırma, depo çökme yalıtımı, sistem, kayıt
  - `o8`: drone bulma, telemetri, elle eksenler, stream
  - `o9`: depo, kayıt, sistem
- Çıktıda `ERROR` / `ERR` olmamalı ve dökümler beklenen ekranları göstermeli. Dökümleri okuyarak doğrula;
  çıktıda yalnızca "hata yok" olması ekranın doğru olduğunu göstermez.

### 8.4 Ekran görüntüsü (kullanıcıya göstermek için)

Simin `screen_*.html` dosyalarının `<pre>` içeriğini bir HTML ızgarasına koy, Playwright ile
`deviceScaleFactor: 2` kullanarak `page.screenshot` al. Görüntüyü scratchpad'e yaz ve `SendUserFile` ile
gönder.

- Playwright önceden kurulu: `require('playwright')`, `chromium.launch()`.
- Kontrol karakterlerini (`\x00-\x1f`) `•` ile değiştir.
- Önceki örnek: 6 ekranlık kolaj (ana ekran, harita, pusula, konum formu, madenci, sistem). Pocket
  çerçevesi için arka plan `#C6C08A`, içerik `#111`.

### 8.5 Sim / harness'e dokunurken

- Sim, CC API'sinin bir alt kümesini taklit eder. Yeni bir CC fonksiyonu kullanırsan
  (ör. `os.day`, `textutils.formatTime`) sime de ekle. Yoksa sim, gerçek oyunda olmayan bir çökme gösterir.
- Harness'teki `keys` tablosunda yalnızca harfler ve temel tuşlar var. Gerekirse genişlet.

## 9. Geçmiş (kısa)

- PR #1 (`claude/trusting-gates-sezyep`): `arac` (thruster gemisi) ve kişisel Redstone Link Bridge modu. Birleşti.
- PR #2 (`claude/cool-mayer-grgijk`): cep ana ekranına oyun içi saat ve gün/gece göstergesi, harita üst
  çubuğuna saat. Birleşti.
- PR #3 (aynı dal): haritaya waypoint'ler (isim, renk, koordinat, POZISYONUM, yol tarifi). Birleşti.
- `claude/cep-os`: `personel_computer.lua` tamamen CepOS'a dönüştürüldü (servisler + uygulamalar).
  `hivemind/drone` yükleyicileri, README'ler ve sim CepOS'a göre güncellendi. Test araçları
  `cepos/test/`'e alındı. **Birleştirilmedi; kullanıcıya soruldu.**
- Kullanıcı CepOS'u oyunda denediğinde ilk geri bildirimler büyük ihtimalle ekran yerleşimi, dokunma
  hedefleri ya da gerçek CC davranışının simden farklı olduğu yerler hakkında olacak. Hata gelirse önce
  `/cepos/hata.log` içeriğini iste (SISTEM > KAYIT'ta da görünür).
