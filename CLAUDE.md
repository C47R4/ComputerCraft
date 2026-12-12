# Claude için notlar

Kullanıcıya yönelik belgeler her klasörün `README.md`'si (Türkçe). Alt klasörlerdeki `CLAUDE.md`'ler o
klasörde çalışırken yüklenir. Değişmeyen kuralları buraya yaz. Durum bilgisini (hangi dal birleşti vb.) yazma,
onu git söyler. Kodda zaten yazan API listelerini de buraya kopyalama.

## Kullanıcı ve çalışma biçimi

- Kullanıcı Türkçe ve çoğu zaman Türkçe karaktersiz yazar. Cevaplar Türkçe olmalı. Tasarımı genellikle
  bize bırakır, ama dünyasında kurulu verileri bozma: dosya adlarını ve biçimlerini koru.
- Oyun: Minecraft 1.21.1 NeoForge + CC:Tweaked, Create, Create Aeronautics/Avionics, Create: New Age,
  Advanced Peripherals, CC: Sable, kişisel Redstone Link Bridge modu (`mods/`).
- **"maine ekle"**: PR aç ve birleştir. Bunu yalnızca kullanıcı istediğinde yap. `gh pr` çalışmaz:
  - açmak: `gh api repos/C47R4/ComputerCraft/pulls -f title=.. -f head=<dal> -f base=main -f body=..`
  - birleştirmek: `gh api -X PUT repos/C47R4/ComputerCraft/pulls/<n>/merge`
- Kullanıcı "farklı bir dalda" derse yeni bir `claude/<konu>` dalı aç.
- Kullanıcı sık sık ekran görüntüsü ister. Simülatör çıktısından çekilir (`cepos/test/README.md`).
- **Kod oyunda hiç çalıştırılmadı.** Bunu her raporda açıkça söyle. Doğrulamadığın bir şeyi doğrulanmış
  gibi yazma. Bir keresinde `luac` yokken "sözdizimi hatası yok" denildi ve yanlış çıktı.
- Commit mesajları Türkçe, ASCII ve kısa olsun. Model adını hiçbir yere yazma.

## Kod kuralları

- Kod CC:Tweaked'te (Lua 5.2 tabanlı, `//` ve bit operatörleri var), simde (Lua 5.4) ve harness'te
  (fengari, Lua 5.3) çalışmalı.
- **Ekrana giden metin ve kod yorumları ASCII olmalı.** CC fontunda ş, ğ, ı, ö, ü, ç yok. README'ler normal
  Türkçe karakterle yazılır.
- Lua desenlerinde `%g` kullanma; yerine `[%w%p ]` yaz. Advanced pocket ekranı 26x20 karakterdir. Disk ~1 MB.
- Kurulum her zaman şu biçimdedir:
  `wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/<dal>/<x>/install.lua <rol> [dal]`.
  Yükleyiciler önce her şeyi indirir; biri inmezse hiçbir şeyi değiştirmez. Yeni dosya eklersen
  yükleyicinin dosya listesine de ekle.

## Repo haritası

| Yol | Ne |
|---|---|
| `hivemind/` | Kontrolcü + turtle sürüsüyle maden sistemi, monitör paneli, karakol sunucusu, simülatör (`tools/sim.lua`) |
| `cepos/` | Pocket computer işletim sistemi CepOS (servisler + uygulamalar). `cepos/test/` oyun dışı testler |
| `drone/` | Tilt-rotor kargo drone (`drone.lua`), pervane pod'ları, eski kumanda (`remote.lua`) |
| `teleport/` | Monitörden contraption seçip dispenser'a koyan ışınlanma/asansör kontrolcüsü |
| `arac/arac.lua` | 16 Redstone Link'li thruster gemisi. Cepten `arac kumanda <id>` ile sürülür |
| `mods/ccredstonelinkbridge/` | Bridge modunun kişisel Java çatalı (kalıcı sinyal, `setSignals`, watchdog) |
| `storage_server.lua` | `storage_data_ping` sorgusuna doluluk yüzdeleriyle cevap verir |
| `cropfarm.lua`, `sugarcane.lua`, `miner.lua`, `nether_miner.lua` | Kullanıcının eski programları. İstenmedikçe dokunma |

## Ağ protokolleri (rednet)

| Protokol | Kim ↔ kim | Ayrıntı |
|---|---|---|
| `hivemind` | kontrolcü ↔ turtle/karakol | `hivemind/lib/net.lua`. Cep bu protokolü asla kullanmaz |
| `hivemind_view` | cep → kontrolcü, salt okunur | İstek/cevap biçimi `hivemind/lib/viewsrv.lua`'nın başında |
| `kargo_drone` | cep ↔ drone | `cepos/services/drone.lua`'nın başında |
| `kargo_drone_pod` | drone → pod | `drone/pod.lua` |
| `storage_data_ping` | cep → depo sunucusu | Broadcast; cevap `{ {name, value}, ... }` |
| `arac`, `arac_durum` | cep ↔ gemi | `arac/arac.lua` |
| `teleport` | cep ↔ ışınlanma bilgisayarı | `teleport/teleport.lua` ve `cepos/services/teleport.lua`'nın başında |

## Test

Konteynerde `lua` ve `luac` yok. Kurulum, komutlar ve beklenen sonuçlar `cepos/test/README.md`'de. En azından
sözdizimi denetimi ve simülatör her değişiklikten sonra çalıştırılmalı.
