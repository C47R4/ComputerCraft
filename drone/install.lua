-- Kargo Drone kurulum betigi
-- Kullanim:
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/drone/install.lua [drone|pod|remote] [dal]
-- Arguman verilmezse cep bilgisayarinda "remote", digerlerinde "drone" kurar.
-- [dal]: main disindaki bir daldan kurmak icin (ornek: claude/fervent-mayer-nlme4u)
local args = { ... }
local BRANCH = args[2] or "main"
local BASE = "https://raw.githubusercontent.com/C47R4/ComputerCraft/" .. BRANCH .. "/drone/"
local role = args[1] or (pocket and "remote" or "drone")
local file = ({ drone = "drone.lua", pod = "pod.lua", remote = "remote.lua" })[role]
if not file then error("Rol: drone | pod | remote", 0) end

local res, err = http.get(BASE .. file)
if not res then error("Indirilemedi: " .. tostring(err), 0) end
local body = res.readAll()
res.close()
local f = fs.open("/" .. file, "w"); f.write(body); f.close()

local name = file:gsub("%.lua$", "")
f = fs.open("/startup.lua", "w")
f.write('shell.run("/' .. file .. '")\n')
f.close()
print(file .. " kuruldu (acilista otomatik baslar).")
if role == "drone" then print("Simdi: " .. name .. " setup") else print("Simdi: " .. name) end
