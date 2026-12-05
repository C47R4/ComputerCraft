-- Hover Motoru kurulum betigi
-- Kullanim:
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hover/install.lua [motor|pod|tablet] [dal]
-- Arguman verilmezse cep bilgisayarinda "tablet", digerlerinde "motor" kurar.
local args = { ... }
local BRANCH = args[2] or "main"
local ROOT = "https://raw.githubusercontent.com/C47R4/ComputerCraft/" .. BRANCH .. "/hover/"
local role = args[1] or (pocket and "tablet" or "motor")
local file = ({ motor = "hover.lua", pod = "pod.lua", tablet = "tablet.lua" })[role]
if not file then error("Rol: motor | pod | tablet", 0) end

local res, err = http.get(ROOT .. file)
if not res then error("Indirilemedi: " .. tostring(err), 0) end
local body = res.readAll()
res.close()
local f = fs.open("/" .. file, "w"); f.write(body); f.close()

f = fs.open("/startup.lua", "w")
f.write('shell.run("/' .. file .. '")\n')
f.close()
print(file .. " kuruldu (acilista otomatik baslar).")
if role == "motor" then
  print("Pod'lari da kurup acin, sonra: hover setup")
elseif role == "pod" then
  print("Simdi: pod  (sonra ana bilgisayarda hover setup)")
else
  print("Bu tabletin ID'si: " .. os.getComputerID())
  print("Simdi: tablet")
end
