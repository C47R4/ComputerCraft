-- Hover Arac kurulum betigi
-- Kullanim:
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hover/install.lua [hover|remote] [dal]
-- Arguman verilmezse cep bilgisayarinda "remote", digerlerinde "hover" kurar.
local args = { ... }
local BRANCH = args[2] or "main"
local ROOT = "https://raw.githubusercontent.com/C47R4/ComputerCraft/" .. BRANCH .. "/"
local role = args[1] or (pocket and "remote" or "hover")
local src = ({ hover = "hover/hover.lua", remote = "hover/remote.lua" })[role]
if not src then error("Rol: hover | remote", 0) end
local file = src:match("[^/]+$")

local res, err = http.get(ROOT .. src)
if not res then error("Indirilemedi: " .. tostring(err), 0) end
local body = res.readAll()
res.close()
local f = fs.open("/" .. file, "w"); f.write(body); f.close()

f = fs.open("/startup.lua", "w")
f.write('shell.run("/' .. file .. '")\n')
f.close()
print(file .. " kuruldu (acilista otomatik baslar).")
if role == "hover" then print("Simdi: hover setup") else print("Simdi: remote") end
