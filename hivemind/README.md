# Hivemind Miner Sistemi (CC:Tweaked)

Merkezi bir kontrolcünün yönettiği, sürü halinde maden kazan turtle sistemi.

- **Kontrolcü bilgisayar**: sürülerin beyni. Her adımı hesaplar, damarlara kol gönderir, haritayı tutar.
- **Kontrol paneli (monitör)**: sürü sekmeleri, komut düğmeleri, üye durumu ve keşfedilen haritanın canlı görünümü.
- **Sürüler**: her sürüde 7 miner + 3 chunk loader. İstediğin kadar sürü oluşturup ayrı ayrı yapılandırabilirsin.

## Formasyon

Rota yönüne göre (yukarısı = ilerleme yönü):

```
            [@]             @  = lider
       [<]  [M]  [>]        M  = ana loader (liderin arkasında, asla ayrılmaz)
    [<]     [s]     [>]     s  = yedek loaderlar (S1, S2)
 [<]        [s]        [>]  <> = sol (L1-L3) ve sağ (R1-R3) kollar
```

Sürü ilerlerken 7 blok genişliğinde kesintisiz bir koridor kazar (`spread=1`). Loaderlar kazamadığı
için bu koridor ve kazılan damar tünelleri üzerinden A* ile hareket eder.

## Çalışma mantığı

1. Her turtle her adımda önündeki, üstündeki ve altındaki bloğu inceler ve **konumuyla birlikte**
   kontrolcüye bildirir (en dıştaki kollar yanlarını da tarar). Kontrolcü bunları 3B haritaya yazar
   (`/hivemap/<chunkX>_<chunkZ>.dat`).
2. Bir cevher görülünce (sürünün zaten kazacağı koridorda değilse) **cevhere en yakın boştaki kol**
   damarı kazmaya gönderilir. Kol, damarı komşu cevherleri takip ederek bitirir ve yerine döner.
3. Cevher **ana loaderın (M) yüklediği chunk alanının dışındaysa** boştaki bir yedek loader (S1/S2)
   kolun peşinden gönderilir. **Boşta loader yoksa kol gönderilmez** (damar atlanır, panelde "Atla" sayacı).
   Kol ana loader alanında kalacaksa damar takibi o alanla sınırlandırılır.
4. Damar kazılırken sürü ileri gitmez, **lider damar yönüne doğru yanlamasına kayar** (`detourMax`).
   Tüm damar işlemleri bitince sürü **eski rotaya geri döner** ve ilerlemeye devam eder.
5. Loaderların yakıtı azalınca önlerindeki turtle (lider → M → S1 → S2) arkasını dönüp kömür aktarır.
6. Envanter dolarsa, yakıt eve dönmeye yetmeyecek seviyeye inerse ya da rota bittiyse sürü
   başlangıç noktasına döner, park eder ve altlarında sandık varsa yükü boşaltır.

Konumlar GPS ile alınır, sonra hareketle takip edilir (her 100 harekette GPS ile doğrulanır).
Turtle/kontrolcü yeniden başlarsa kaldığı yerden devam eder (bekleyen komut tekrar gönderilir).

## Gerekenler

- Çalışan bir **GPS kulesi** (4 bilgisayar + kablosuz/ender modem, `gps host`).
- **Kontrolcü**: bilgisayar + kablosuz veya **ender modem** (uzak mesafe için ender modem önerilir),
  isteğe bağlı **gelişmiş monitör** (en az 4x3 önerilir).
- **Miner (x7)**: turtle + elmas kazma + kablosuz/ender modem. Başlangıçta biraz kömür.
- **Chunk loader (x3)**: turtle + Advanced Peripherals **Chunky Turtle** upgrade'i + kablosuz/ender modem.
  Bol kömür/kömür bloğu koyun (loaderlar kazamaz, yakıtı ancak aktarımla alır).
  Advanced Peripherals ayarındaki chunk yükleme yarıçapını `loaderRadius` ile aynı yapın
  (koridorun tamamının yüklü kalması için en az 1 önerilir).

## Kurulum

Kontrolcüde:
```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hivemind/install.lua controller
```
Her miner turtle'da:
```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hivemind/install.lua miner
```
Her loader turtle'da (chunky upgrade otomatik algılanır, yine de belirtmek iyidir):
```
wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hivemind/install.lua loader
```
> Not: Dosyalar `main` dalından indirilir. Başka bir daldan kurmak için `install.lua` içindeki `BRANCH`'i değiştirin.

Kurulum `startup.lua` yazar; bilgisayarlar yeniden başlayınca program otomatik açılır.

## Kullanım

1. Turtle'ları maden girişindeki açık bir alana koyun. Ekranda konum ve "Kontrolcu" görünmeli.
2. Kontrolcü terminalinde:
   ```
   new alpha                     -- sürü oluştur (panelde [+] de olur)
   fill alpha                    -- boştaki 7 miner + 3 loader'ı ata (panelde FILL)
   set alpha origin 120 -20 340  -- kazının başlayacağı nokta (verilmezse liderin konumu)
   set alpha heading north       -- rota yönü (verilmezse liderin baktığı yön)
   set alpha length 300          -- rotada kaç blok gidilecek
   start alpha                   -- yerleş ve kazmaya başla (panelde START)
   ```
3. Panelden: `DEPLOY` (sadece yerleş), `START`, `PAUSE`, `RECALL` (eve dön), `STOP` (acil durdurma),
   `FILL`. Harita için `Y-`/`Y+` (katman), `TAKIP` (lideri takip et), ok tuşları ve `ORTALA`.

Diğer komutlar: `list`, `swarms`, `info <ad>`, `assign <ad> <slot> <id>`, `unassign <id>`,
`del <ad>`, `log [n]`, `ores` (haritadaki kazılmamış cevherler), `save`, `exit`.

### Sürü ayarları (`set <ad> <anahtar> <değer>`)

| Anahtar | Varsayılan | Açıklama |
|---|---|---|
| `length` | 256 | Rota uzunluğu (blok) |
| `spread` | 1 | Kollar arası yanal mesafe. >1 daha geniş tarar ama loaderlar kol tünellerine ulaşamaz |
| `detourMax` | 4 | Damar için rotadan en fazla sapma (0 = sapma yok) |
| `loaderRadius` | 1 | Chunky turtle yükleme yarıçapı (chunk) |
| `veinMax` | 64 | Bir damarda kazılacak en fazla blok |
| `veinRadius` | 12 | Damar takibinin cevherden en fazla uzaklığı |
| `veinReach` | 24 | Bundan uzak cevherlere kol gönderilmez |
| `fuelMargin` | 150 | Eve dönüş için ekstra yakıt payı |
| `loaderFuelMin` | 1200 | Bu seviyenin altındaki loadera yakıt aktarılır |
| `stepTimeout` | 45 | Bir formasyon adımı için bekleme (sn) |

Genel ayarlar (cevher listesi, çöp listesi, korunan bloklar, yakıt eşikleri) `lib/config.lua`'dadır.
Güncellemede kaybolmaması için değişiklikleri `/hivemind/local.lua` dosyasına yazın:
```lua
return { orePatterns = { "_ore$", "^ancient_debris$", "^amethyst_cluster$" } }
```

## Panel renkleri

Gri = boş/kazılmış, açık gri = taş, siyah = bilinmiyor, `*` = cevher
(kahverengi kömür, pembe demir, turuncu bakır, sarı altın, kırmızı redstone, mavi lapis,
açık mavi elmas, yeşil zümrüt, mor antik kalıntı). `~` mavi su, turuncu lav.
Turtle'lar: `@` lider, `<` `>` kollar, `M` ana loader, `s` yedek loader (sarı = görevde, kırmızı = çevrimdışı).

## Dosyalar

| Dosya | Görev |
|---|---|
| `controller.lua` | Kontrolcü ana programı, komut satırı |
| `agent.lua` | Turtle programı (miner/loader) |
| `lib/swarm.lua` | Sürü beyni: formasyon, damar dağıtımı, loader takibi, eve dönüş |
| `lib/nav.lua` | Turtle hareket, GPS, tarama |
| `lib/map.lua` | 3B harita deposu |
| `lib/astar.lua` | Loaderlar için yol bulma |
| `lib/panel.lua` | Monitör arayüzü |
| `lib/sched.lua`, `lib/net.lua`, `lib/util.lua`, `lib/config.lua` | Yardımcılar |
| `tools/sim.lua` | Oyun dışı test simülatörü (`lua5.4 hivemind/tools/sim.lua`) |

## Bilinen sınırlamalar

- Yakıt aktarımı sadece lider→M→S1→S2 zincirindedir; liderin kömürü bitince zincir durur.
  Loaderlara başlangıçta bol yakıt koyun.
- Envanter boşaltmak için vanilla ender chest çalışmaz (turtle'lar erişemez);
  EnderStorage gibi bir mod sandığı `dumpChests` listesine eklenebilir. Yoksa sürü dolunca eve döner.
- Kazamayan loaderlar, kazılmış alan dışına çıkamaz; düşen çakıl yolu kapatırsa bir sonraki adımda yeni yol aranır.
