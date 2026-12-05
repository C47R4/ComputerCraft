-- Hivemind ayarlari.
-- Degistirmek icin bu dosyayi duzenleyin ya da /hivemind/local.lua olusturup
-- degistirmek istediginiz alanlari iceren bir tablo dondurun:
--   return { loaderFuelTarget = 4000, swarmDefaults = { length = 512 } }
local cfg = {
  protocol = "hivemind",
  viewProtocol = "hivemind_view",   -- cep bilgisayari izleyicisi (salt okunur, turtle'lara ulasmaz)
  controllerHost = "controller",
  heartbeat = 1.5,          -- turtle durum bildirimi (sn)
  moveRetries = 80,         -- bir hareket icin en fazla deneme
  gpsResync = 100,          -- her N harekette GPS ile konum dogrulama
  minY = -59,               -- bunun altina damar takibi yapilmaz (bedrock)

  -- Kazilacak/tutulacak bloklar (focus / good to have) lib/blocks.lua'da tanimlidir ve
  -- panelden ya da terminalden ("blocks", "block add ...") yonetilir.
  -- Listelerde olmayan her esya (yakit haric) envantere girdigi anda yere atilir.
  invCheckEvery = 40,       -- her N harekette tam envanter kontrolu (gozden kacanlari atar)

  -- Asla kirilmayacak bloklar (tam isme pattern)
  protectedPatterns = { "bedrock", "^computercraft:", "chest", "spawner", "shulker", "barrel", "vault" },

  -- Yakit sayilan esyalar
  fuelItems = {
    ["minecraft:coal"] = true, ["minecraft:charcoal"] = true,
    ["minecraft:coal_block"] = true,
  },

  -- Envanter dolunca bosaltmak icin yerlestirilebilen sandiklar (ornegin EnderStorage)
  dumpChests = { ["enderstorage:ender_chest"] = true },

  -- Karakolda hizmet: bu yakit seviyesine kadar yakar, yaninda su kadar yakit esyasi tasir
  outpostMinerFuel = 5000, outpostMinerKeep = 16,
  outpostLoaderFuel = 5000, outpostLoaderKeep = 64,

  minerRefuelAt = 1000,     -- miner yakiti bunun altina inince envanterden yakar
  minerFuelTarget = 2500,
  loaderRefuelAt = 1200,    -- loader yakiti bunun altina inince envanterden yakar...
  loaderFuelTarget = 2500,  -- ...bu seviyeye kadar

  -- Her suru icin varsayilanlar (shell: set <suru> <anahtar> <deger>)
  swarmDefaults = {
    length = 256,           -- rotada gidilecek blok sayisi (elle kazi; otomatikte serit uzunlugu kareden gelir)
    area = 64,              -- otomatik kazi: karakolu ortalayan karenin kenari (blok). Her katta kare tamamen taranir
    spread = 1,             -- kollar arasi yanal bosluk (1 = bitisik, loaderlar her yere ulasir)
    detourMax = 4,          -- damar icin liderin rotadan sapabilecegi en fazla blok
    loaderRadius = 1,       -- chunky turtle yukleme yaricapi (chunk). AP ayariyla ayni olmali
    veinMax = 64,           -- bir damarda kazilacak en fazla blok (kol basina)
    veinArms = 6,           -- bir damara ayni anda gidebilecek en fazla kol (1 = eski davranis, tek kol)
    veinRadius = 12,        -- damar takibinin cevher noktasindan en fazla uzakligi
    veinReach = 24,         -- bundan uzak cevherlere kol gonderilmez
    veinTimeout = 400,      -- (sn) bir damar operasyonu en fazla bu kadar surer
    lookAhead = 5,          -- bir kol damar kazarken formasyon bu kadar blok daha ilerleyip yeni cevher arar
                            -- (bulunanlara bostaki kollar ayni anda gider). 0 = damar bitene kadar bekle
    stepTimeout = 45,       -- (sn) bir formasyon adimi icin bekleme
    fuelMargin = 150,       -- eve donus icin ekstra yakit payi
    loaderFuelMin = 1200,   -- loader yakiti bunun altina inince onundeki turtle yakit verir
    feedCount = 16,
    minerFeedMin = 1000,    -- miner yakiti bunun altindaysa ve komuru yoksa baska miner komur verir
    helperDist = 4,         -- yardimci loader kola bu mesafeden fazla uzaklasirsa takip eder
    offlineGrace = 60,      -- (sn) cevrimdisi uye icin beklenecek sure
  },

  -- Konvoy (recall / karakola donus / uzaktan deploy): turtle'lar arasinda kalan bos blok.
  -- Herkes durmadan ilerler; biri durursa arkasindakiler (ve ondekiler) onu bekler.
  convoyGap = 2,
  convoySlack = 2,          -- ondekinin arkadakinden fazladan acilabilecegi blok (gecikme tamponu)

  saveInterval = 30,
  mapDir = "/hivemap",
  stateFile = "/hivemind/state.db",
  astarMax = 6000,
}

if fs and fs.exists("/hivemind/local.lua") then
  local ok, over = pcall(dofile, "/hivemind/local.lua")
  if ok and type(over) == "table" then
    for k, v in pairs(over) do
      if type(v) == "table" and type(cfg[k]) == "table" then
        for k2, v2 in pairs(v) do cfg[k][k2] = v2 end
      else
        cfg[k] = v
      end
    end
  end
end

return cfg
