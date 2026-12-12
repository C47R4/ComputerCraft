-- Hivemind kurulum betigi
-- Kullanim:
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hivemind/install.lua [controller|station|miner|loader|pocket] [dal]
-- pocket: cep bilgisayarina CepOS kurar (cepos/install.lua).
-- Arguman verilmezse turtle'da "miner" (chunky upgrade varsa otomatik loader), bilgisayarda "controller" kurar.
-- Ikinci arguman (istege bagli): dosyalarin indirilecegi GitHub dali (varsayilan main).
local BRANCH = ({ ... })[2] or "main"
local ROOT = "https://raw.githubusercontent.com/C47R4/ComputerCraft/" .. BRANCH .. "/"
local BASE = ROOT .. "hivemind/"

local common = { "lib/util.lua", "lib/config.lua", "lib/net.lua", "lib/blocks.lua" }
local controllerFiles = { "lib/map.lua", "lib/astar.lua", "lib/sched.lua", "lib/outpost.lua", "lib/unit.lua", "lib/swarm.lua", "lib/render3d.lua", "lib/score.lua", "lib/watch.lua", "lib/viewsrv.lua", "lib/panel.lua", "controller.lua" }
local turtleFiles = { "lib/nav.lua", "agent.lua" }
local stationFiles = { "lib/outpost.lua", "station.lua" }

local role = ({ ... })[1]
if not role then role = (turtle and "miner") or (pocket and "pocket") or "controller" end

-- Cep bilgisayari: CepOS isletim sistemi (harita, pusula, konumlar, madenci takip, depo, drone)
if role == "pocket" then
  local res, err = http.get(ROOT .. "cepos/install.lua")
  if not res then error("Indirilemedi: " .. tostring(err), 0) end
  local body = res.readAll()
  res.close()
  local fn = assert(load(body, "@cepos/install.lua", "t", _ENV))
  fn(BRANCH)   -- indirir, kurar ve yeniden baslatir
  return
end
if role ~= "controller" and role ~= "miner" and role ~= "loader" and role ~= "station" then
  error("Rol: controller | station | miner | loader | pocket", 0)
end
if (role == "miner" or role == "loader") and not turtle then error("miner/loader sadece turtle'a kurulur", 0) end

local function download(file)
  local url = BASE .. file
  local res, err = http.get(url)
  if not res then error("Indirilemedi: " .. url .. " (" .. tostring(err) .. ")", 0) end
  local body = res.readAll()
  res.close()
  local path = "/hivemind/" .. file
  fs.makeDir(fs.getDir(path))
  local f = fs.open(path, "w")
  f.write(body)
  f.close()
  print("  " .. file)
end

print("Hivemind kuruluyor (" .. role .. ", dal: " .. BRANCH .. ")...")
local files = {}
for _, f in ipairs(common) do files[#files + 1] = f end
local roleFiles = (role == "controller" and controllerFiles) or (role == "station" and stationFiles) or turtleFiles
for _, f in ipairs(roleFiles) do files[#files + 1] = f end
for _, f in ipairs(files) do download(f) end

if role == "loader" then
  local f = fs.open("/hivemind/kind.txt", "w"); f.write("loader"); f.close()
elseif role == "miner" and fs.exists("/hivemind/kind.txt") then
  fs.delete("/hivemind/kind.txt")
end

local program = (role == "controller" and "/hivemind/controller.lua") or (role == "station" and "/hivemind/station.lua")
  or "/hivemind/agent.lua"
local f = fs.open("/startup.lua", "w")
f.write('shell.run("' .. program .. '")\n')
f.close()

print("Kurulum tamam. Yeniden baslatiliyor...")
os.sleep(1)
os.reboot()
