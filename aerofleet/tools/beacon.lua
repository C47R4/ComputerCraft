-- Yon isaretcisi (gps2 yon kaynagi).
-- Aracin BURNUNA ikinci bir bilgisayar + kablosuz modem koyun ve bunu calistirin:
--   beacon <ana bilgisayar id>
-- Ana bilgisayar (device.lua) vehicle.lua'da su ayarla yonu hesaplar:
--   pose = { heading = { type = "gps2", beacon = <bu bilgisayarin id'si>, offset = 0 } }
-- Iki bilgisayar arasi mesafe ne kadar fazlaysa yon o kadar hassas olur (en az 4-5 blok onerilir).
local target = tonumber(({ ... })[1])
if not target then error("Kullanim: beacon <ana bilgisayar id>", 0) end
local modem = peripheral.find("modem", function(_, m) return m.isWireless and m.isWireless() end)
  or peripheral.find("modem")
if not modem then error("Modem yok", 0) end
rednet.open(peripheral.getName(modem))
print("Yon isaretcisi -> #" .. target)
while true do
  local x, y, z = gps.locate(0.5)
  if x then rednet.send(target, { x = x, y = y, z = z, t = os.epoch("utc") / 1000 }, "aerofleet_beacon") end
  os.sleep(0.1)
end
