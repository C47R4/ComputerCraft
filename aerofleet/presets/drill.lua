-- SONDAJ / KAZI araci (altinda Create drill'ler). /aerofleet/vehicle.lua olarak kopyalayin.
return {
  name = "drill-1",
  kind = "drill",
  caps = { "drill", "cargo" },
  home = "hangar",

  pose = { position = { type = "gps" }, heading = { type = "motion" } },  -- hassas yon icin: { type = "gps2", beacon = <id> }

  controls = {
    thrust = { type = "rsc", peripheral = "Create_RotationSpeedController_0", max = 128 },
    yaw    = { type = "rs", side = "left", neg = "right" },
    lift   = { type = "rsc", peripheral = "Create_RotationSpeedController_1", max = 128 },
    drill  = { type = "rs", side = "bottom", analog = false },  -- matkaplari donduren debriyaj/gearshift
    unload = { type = "rs", side = "top", analog = false },
  },

  sensors = { cargo = "auto" },

  drill = {
    channel = "drill",
    cargoMax = 0.9,            -- bu dolulukta depoya gider
    descendSpeed = 0.6,        -- kazarken alcalma hizi (blok/sn)
    stallTime = 8,             -- (sn) bu kadar alcalamazsa hucreyi gecer (bedrock vb.)
  },
}
