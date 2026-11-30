-- MERDIVEN araci (sirtinda acilir merdiven). /aerofleet/vehicle.lua olarak kopyalayin.
-- Merdiven ornegin mechanical piston / rope pulley ile acilir; kanal redstone ile surer.
return {
  name = "merdiven-1",
  kind = "ladder",
  caps = { "deploy", "ladder" },
  home = "hangar",

  pose = { position = { type = "gps" }, heading = { type = "motion" } },  -- hassas yon icin: { type = "gps2", beacon = <id> }

  controls = {
    thrust = { type = "rsc", peripheral = "Create_RotationSpeedController_0", max = 96 },
    yaw    = { type = "rs", side = "left", neg = "right" },
    lift   = { type = "rsc", peripheral = "Create_RotationSpeedController_1", max = 96 },
    ladder = { type = "rs", side = "top", analog = false },
  },

  deployDelay = 3,             -- merdiven kapandiktan sonra kalkmadan once bekleme (sn)
  flight = { arriveDist = 0.8, arriveSpeed = 0.3 },   -- merdiven icin daha hassas durus
}
