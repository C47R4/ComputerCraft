-- Kargo Drone kurulum betigi
-- Kullanim:
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/drone/install.lua [drone|pod|remote|remote_basit] [dal]
-- Arguman verilmezse cep bilgisayarinda "remote", digerlerinde "drone" kurar.
--   remote       : cep bilgisayari uygulamasi (personel_computer.lua): drone kumandasi + harita + depo
--                  (+ madenci takip, madenci kontrolcusu varsa). Madenci sistemi olmadan da calisir.
--   remote_basit : sadece drone kumandasi (eski remote.lua, klavyeyle)
-- [dal]: main disindaki bir daldan kurmak icin (ornek: claude/fervent-mayer-nlme4u)
local args = { ... }
local BRANCH = args[2] or "main"
local ROOT = "https://raw.githubusercontent.com/C47R4/ComputerCraft/" .. BRANCH .. "/"
local role = args[1] or (pocket and "remote" or "drone")
local src = ({ drone = "drone/drone.lua", pod = "drone/pod.lua", remote = "personel_computer.lua",
  remote_basit = "drone/remote.lua" })[role]
if not src then error("Rol: drone | pod | remote | remote_basit", 0) end
local file = ({ remote = "pocket_app.lua", remote_basit = "remote.lua" })[role] or src:match("[^/]+$")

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
elseif role == "remote" then
  print("Cep uygulamasi: ana ekranda 4 DRONE.")
  print("Bu cihazin ID'si: " .. os.getComputerID())
  os.sleep(1)
  os.reboot()
else print("Simdi: " .. file:gsub("%.lua$", "")) end
