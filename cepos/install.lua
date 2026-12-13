-- CepOS kurulumu / guncellemesi
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/cepos/install.lua [dal]
-- Butun dosyalar once indirilir; biri bile inmezse hicbir sey degismez. Veriler (/pmap harita,
-- /waypoints.db konumlar, /remote.cfg drone secimi) korunur. Sonunda yeniden baslatir.
-- SISTEM > GUNCELLE de bu betigi calistirir.
local BRANCH = ({ ... })[1] or "main"
local BASE = "https://raw.githubusercontent.com/C47R4/ComputerCraft/" .. BRANCH .. "/cepos/"
local DEST = "/cepos/"

local FILES = {
  "boot.lua", "kernel.lua", "install.lua",
  "lib/util.lua", "lib/ui.lua",
  "services/net.lua", "services/clock.lua", "services/gps.lua", "services/hive.lua", "services/mapdata.lua",
  "services/waypoints.lua", "services/drone.lua", "services/target.lua", "services/storage.lua",
  "services/teleport.lua", "apps/teleport.lua",
  "apps/home.lua", "apps/harita.lua", "apps/pusula.lua", "apps/konumlar.lua", "apps/hedef.lua",
  "apps/madenci.lua", "apps/depo.lua", "apps/drone.lua", "apps/sistem.lua",
}

if not http then error("HTTP kapali: sunucuda http API'si acik olmali", 0) end
if not pocket then print("Not: CepOS cep bilgisayari (pocket) icin yapildi.") end

print("CepOS indiriliyor (dal: " .. BRANCH .. ")...")
local got = {}
for _, file in ipairs(FILES) do
  local res, err = http.get(BASE .. file)
  if not res then error("Indirilemedi: " .. file .. " (" .. tostring(err) .. ")\nHicbir sey degismedi.", 0) end
  got[file] = res.readAll()
  res.close()
  print("  " .. file)
end

for _, file in ipairs(FILES) do
  local path = DEST .. file
  fs.makeDir(fs.getDir(path))
  local f = fs.open(path, "w")
  if not f then error("Yazilamadi: " .. path .. " (disk dolu?)", 0) end
  f.write(got[file])
  f.close()
end
local f = fs.open(DEST .. "dal.txt", "w"); f.write(BRANCH); f.close()
f = fs.open("/startup.lua", "w"); f.write('shell.run("/cepos/boot.lua")\n'); f.close()
if fs.exists("/pocket_app.lua") then fs.delete("/pocket_app.lua") end   -- eski tek dosyalik uygulama

print("CepOS kuruldu. Yeniden baslatiliyor...")
os.sleep(1)
os.reboot()
