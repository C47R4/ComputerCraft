-- Hivemind ayarlari.
-- Degistirmek icin bu dosyayi duzenleyin ya da /hivemind/local.lua olusturup
-- degistirmek istediginiz alanlari iceren bir tablo dondurun:
--   return { loaderFuelTarget = 4000, swarmDefaults = { length = 512 } }
local cfg = {
  protocol = "hivemind",
  controllerHost = "controller",
  heartbeat = 1.5,          -- turtle durum bildirimi (sn)
  moveRetries = 80,         -- bir hareket icin en fazla deneme
  gpsResync = 100,          -- her N harekette GPS ile konum dogrulama
  minY = -59,               -- bunun altina damar takibi yapilmaz (bedrock)

  -- Maden sayilan bloklar (namespace'siz blok adina lua pattern olarak uygulanir)
  orePatterns = { "_ore$", "^ancient_debris$" },

  -- Envanter dolunca atilacak copler
  junk = {
    "minecraft:cobblestone", "minecraft:cobbled_deepslate", "minecraft:stone",
    "minecraft:deepslate", "minecraft:dirt", "minecraft:gravel", "minecraft:sand",
    "minecraft:andesite", "minecraft:diorite", "minecraft:granite", "minecraft:tuff",
    "minecraft:calcite", "minecraft:netherrack", "minecraft:blackstone",
    "minecraft:basalt", "minecraft:smooth_basalt", "minecraft:dripstone_block",
    "minecraft:end_stone", "minecraft:soul_sand", "minecraft:soul_soil",
    "minecraft:flint", "minecraft:sandstone", "minecraft:mossy_cobblestone",
  },

  -- Asla kirilmayacak bloklar (tam isme pattern)
  protectedPatterns = { "bedrock", "^computercraft:", "chest", "spawner", "shulker", "barrel" },

  -- Yakit sayilan esyalar
  fuelItems = {
    ["minecraft:coal"] = true, ["minecraft:charcoal"] = true,
    ["minecraft:coal_block"] = true,
  },

  -- Envanter dolunca bosaltmak icin yerlestirilebilen sandiklar (ornegin EnderStorage)
  dumpChests = { ["enderstorage:ender_chest"] = true },

  minerRefuelAt = 1000,     -- miner yakiti bunun altina inince envanterden yakar
  minerFuelTarget = 2500,
  loaderRefuelAt = 1200,    -- loader yakiti bunun altina inince envanterden yakar...
  loaderFuelTarget = 2500,  -- ...bu seviyeye kadar

  -- Her suru icin varsayilanlar (shell: set <suru> <anahtar> <deger>)
  swarmDefaults = {
    length = 256,           -- rotada gidilecek blok sayisi
    spread = 1,             -- kollar arasi yanal bosluk (1 = bitisik, loaderlar her yere ulasir)
    detourMax = 4,          -- damar icin liderin rotadan sapabilecegi en fazla blok
    loaderRadius = 1,       -- chunky turtle yukleme yaricapi (chunk). AP ayariyla ayni olmali
    veinMax = 64,           -- bir damarda kazilacak en fazla blok
    veinRadius = 12,        -- damar takibinin cevher noktasindan en fazla uzakligi
    veinReach = 24,         -- bundan uzak cevherlere kol gonderilmez
    veinTimeout = 400,      -- (sn) bir damar operasyonu en fazla bu kadar surer
    stepTimeout = 45,       -- (sn) bir formasyon adimi icin bekleme
    fuelMargin = 150,       -- eve donus icin ekstra yakit payi
    loaderFuelMin = 1200,   -- loader yakiti bunun altina inince onundeki turtle yakit verir
    feedCount = 16,
    helperDist = 4,         -- yardimci loader kola bu mesafeden fazla uzaklasirsa takip eder
    offlineGrace = 60,      -- (sn) cevrimdisi uye icin beklenecek sure
  },

  saveInterval = 30,
  mapDir = "/hivemap",
  stateFile = "/hivemind/state.db",
  astarMax = 6000,
}

if fs and fs.exists("/hivemind/local.lua") then
  local ok, over = pcall(dofile, "/hivemind/local.lua")
  if ok and type(over) == "table" then
    for k, v in pairs(over) do
      if type(v) == "table" and type(cfg[k]) == "table" and k ~= "orePatterns" and k ~= "junk" then
        for k2, v2 in pairs(v) do cfg[k][k2] = v2 end
      else
        cfg[k] = v
      end
    end
  end
end

-- junk listesini kume yap
cfg.junkSet = {}
for _, n in ipairs(cfg.junk) do cfg.junkSet[n] = true end

return cfg
