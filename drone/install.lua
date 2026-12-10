-- Kargo Drone kurulum betigi
-- Kullanim:
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/drone/install.lua [drone|pod|remote|remote_basit] [dal]
-- Arguman verilmezse cep bilgisayarinda "remote", digerlerinde "drone" kurar.
--   remote       : cep bilgisayarina CepOS (cepos/install.lua): drone kumandasi + harita + konumlar + depo
--                  (+ madenci takip, madenci kontrolcusu varsa). Madenci sistemi olmadan da calisir.
--   remote_basit : sadece drone kumandasi (eski remote.lua, klavyeyle)
-- [dal]: main disindaki bir daldan kurmak icin (ornek: claude/fervent-mayer-nlme4u)
local args = { ... }
local BRANCH = args[2] or "main"
local ROOT = "https://raw.githubusercontent.com/C47R4/ComputerCraft/" .. BRANCH .. "/"
local role = args[1] or (pocket and "remote" or "drone")
if role == "remote" then
  local res, err = http.get(ROOT .. "cepos/install.lua")
  if not res then error("Indirilemedi: " .. tostring(err), 0) end
  local body = res.readAll()
  res.close()
  print("Bu cihazin ID'si: " .. os.getComputerID() .. " (drone kurulumunda sorulur)")
  local fn = assert(load(body, "@cepos/install.lua", "t", _ENV))
  fn(BRANCH)   -- CepOS'u kurar ve yeniden baslatir; drone: ana ekranda DRONE
  return
end
local src = ({ drone = "drone/drone.lua", pod = "drone/pod.lua", remote_basit = "drone/remote.lua" })[role]
if not src then error("Rol: drone | pod | remote | remote_basit", 0) end
local file = ({ remote_basit = "remote.lua" })[role] or src:match("[^/]+$")

local res, err = http.get(ROOT .. src)
if not res then error("Indirilemedi: " .. tostring(err), 0) end
local body = res.readAll()
res.close()
local f = fs.open("/" .. file, "w"); f.write(body); f.close()

f = fs.open("/startup.lua", "w")
f.write('shell.run("/' .. file .. '")\n')
f.close()
print(file .. " kuruldu (acilista otomatik baslar).")
if role == "drone" then print("Simdi: drone setup")
else print("Simdi: " .. file:gsub("%.lua$", "")) end
