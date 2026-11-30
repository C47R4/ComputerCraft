-- ITEM TANKI / KARGO araci. /aerofleet/vehicle.lua olarak kopyalayip duzenleyin.
-- Peripheral isimlerini ogrenmek icin: /aerofleet/tools/probe
return {
  name = "kargo-1",            -- her arac icin benzersiz
  kind = "cargo",
  caps = { "cargo" },          -- sunucu "@cargo" ile is verirken bu yetenege bakar
  home = "hangar",             -- (istege bagli) sunucudaki ev duragi adi
  refuel = nil,                -- (istege bagli) yakit duragi adi

  -- Konum / yon kaynagi (bkz. lib/driver.lua). GPS icin dunyada GPS kuleleri gerekir.
  pose = {
    position = { type = "gps" },
    heading = { type = "motion" },   -- onerilen: { type = "gps2", beacon = <burun bilgisayari id> } (README)
  },

  -- Hareket kanallari: thrust (ileri/geri), yaw (donus), lift (yukselme), strafe (yana, istege bagli)
  controls = {
    thrust = { type = "rsc", peripheral = "Create_RotationSpeedController_0", max = 128 },
    yaw    = { type = "rs", side = "left", neg = "right" },
    lift   = { type = "rsc", peripheral = "Create_RotationSpeedController_1", max = 128 },
    -- Alet kanallari (rota eylemleri "load"/"unload" bunlari acar):
    load   = { type = "rs", side = "top", analog = false },     -- ornek: portable storage interface / funnel kilidi
    unload = { type = "rs", side = "bottom", analog = false },
  },

  sensors = {
    cargo = "auto",            -- aractaki tum envanterler (item vault, sandik...)
  },

  flight = {                   -- lib/config.lua'daki flight ayarlarini bu arac icin ezer
    hoverLift = 0.0,
  },
  idleHold = true,             -- is yokken konumu koru
}
