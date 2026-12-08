# CC Redstone Link Bridge — kişisel sürüm (1.1.0-kisisel)

[CC: Redstone Link Bridge](https://www.curseforge.com/minecraft/mc-mods/cc-redstone-link-bridge) modunun
(MIT lisanslı, 1.1.0) kişisel kullanım için düzenlenmiş hâli. Mod kimliği ve blok adı aynı: dünyada duran
bridge blokları ve tarif aynen çalışır. **Dağıtmak için değil.**

## Kurulum

`dist/ccredstonelinkbridge-neoforge-1.1.0-kisisel.jar` dosyasını `mods` klasörüne koyun, **eski
`ccredstonelinkbridge-neoforge-1.1.0.jar`'ı silin**. Sunucuda oynuyorsanız sunucunun `mods` klasörüne de.

Gerekenler (orijinalle aynı): Minecraft 1.21.1, NeoForge 21.1.226+, Create 6+, CC:Tweaked 1.117.1+.

## Neler değişti

| Sorun (orijinal) | Bu sürüm |
|---|---|
| Sinyal gönderildiği an verilip sönüyordu; sürekli tekrar göndermek gerekiyordu | Blok **her tick** sinyali ayakta tutar. Bir kez `sendLinkSignal` yeter, değiştirilene kadar kalır |
| Kanal Create'in link ağından düşerse (blok bir an "yok" sayılırsa, başka bir mod ağı yeniden hesaplarsa) bir daha eklenmiyordu ("registered" bayrağı açık kalıyordu) | Her tick ağda olup olmadığı kontrol edilir, düşmüşse geri eklenir |
| Her çağrı bir tick bekliyor; 16 sinyal sırayla ~0.8 sn | `setSignals` ile hepsi **tek çağrıda** (tek tick) |
| Bilgisayar donar/kapanırsa sinyal sonsuza kadar açık kalır | `setWatchdog(sn)`: o kadar süre çağrı gelmezse bütün sinyaller 0 olur |

## Lua API

```lua
local b = peripheral.find("redstone_link_bridge")
b.sendLinkSignal("minecraft:white_wool", "minecraft:stone", 15) -- kalici
b.setSignals({                                                -- hepsi tek tick'te
  { "minecraft:white_wool", "minecraft:stone", 15 },
  { "minecraft:black_wool", "minecraft:stone", 7 },
  { freq1 = "minecraft:red_wool", freq2 = "minecraft:feather", strength = 0 },
})
b.setWatchdog(1)        -- 1 sn hic cagri gelmezse hepsi 0 (0 = kapali)
b.getWatchdog()         -- saniye; her cagri watchdog'u sifirlar
b.getLinkSignal(f1, f2) -- link agindaki guc
b.getActive()           -- { {freq1, freq2, strength}, ... } (guc > 0)
b.clearAll()
```

## Derleme ve test

```
gradle build                 # build/libs/*.jar
gradle runGameTestServer -x downloadAssets   # gercek Create ile otomatik test
```
Test için `run-libs/` klasörüne Create jar'ının içindeki (`META-INF/jarjar/`) Registrate, Flywheel ve
Ponder jar'ları çıkarılmalı ve `build/moddev/minecraft_assets.properties` yoksa boş bir asset klasörüne
yönlendiren bir dosya yazılmalı (sunucu testi asset kullanmaz). Test (`src/gametest`):
iki frekans tek gönderimle 60 tick kalıcı mı, bridge ağdan dışarıdan atılınca 1 tick'te geri geliyor mu,
0 gönderince sadece o kanal kapanıyor mu, watchdog 1 sn sonra kapatıyor mu.
