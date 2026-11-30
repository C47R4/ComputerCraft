-- YAKIT / SIVI TANKERI. /aerofleet/vehicle.lua olarak kopyalayip duzenleyin.
return {
  name = "tanker-1",
  kind = "tanker",
  caps = { "tanker" },
  home = "hangar",
  refuel = "yakit",            -- kendi yakiti azalinca gidecegi durak

  pose = { position = { type = "gps" }, heading = { type = "motion" } },  -- hassas yon icin: { type = "gps2", beacon = <id> }

  controls = {
    thrust = { type = "rsc", peripheral = "Create_RotationSpeedController_0", max = 128 },
    yaw    = { type = "rs", side = "left", neg = "right" },
    lift   = { type = "rsc", peripheral = "Create_RotationSpeedController_1", max = 128 },
    load   = { type = "rs", side = "top", analog = false },     -- doldurma pompasi
    unload = { type = "rs", side = "bottom", analog = false },  -- bosaltma pompasi
    refuel = { type = "rs", side = "back", analog = false },    -- kendi yakit deposunu doldurma
  },

  sensors = {
    -- Sivi tanklari kapasite bilgisi vermez: capacity (mB) yazin ya da comparator kullanin
    cargo = { { peripheral = "create:fluid_tank_0", capacity = 64000 } },
    fuel  = { { type = "rsin", side = "front" } },             -- yakit tankina bakan comparator
  },
}
