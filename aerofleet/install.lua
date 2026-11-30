-- Aerofleet kurulum betigi
-- Kullanim:
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/aerofleet/install.lua server
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/aerofleet/install.lua device <cargo|tanker|drill|ladder> [ad]
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/aerofleet/install.lua beacon <ana bilgisayar id>
local BRANCH = "main"
local BASE = "https://raw.githubusercontent.com/C47R4/ComputerCraft/" .. BRANCH .. "/aerofleet/"

local common = {
  "lib/util.lua", "lib/config.lua", "lib/net.lua",
  "jobs/init.lua", "jobs/goto.lua", "jobs/route.lua", "jobs/drill.lua", "jobs/deploy.lua", "jobs/home.lua",
}
local serverFiles = { "server.lua" }
local deviceFiles = {
  "lib/driver.lua", "lib/sensors.lua", "lib/flight.lua", "device.lua", "tools/probe.lua", "tools/beacon.lua",
  "presets/cargo.lua", "presets/tanker.lua", "presets/drill.lua", "presets/ladder.lua",
}

local args = { ... }
local role = args[1]
if role ~= "server" and role ~= "device" and role ~= "beacon" then
  error("Kullanim: install server | install device <on-ayar> [ad] | install beacon <ana id>", 0)
end

if role == "beacon" then
  local id = tonumber(args[2])
  if not id then error("Kullanim: install beacon <ana bilgisayar id>", 0) end
  local res = http.get(BASE .. "tools/beacon.lua")
  if not res then error("Indirilemedi", 0) end
  fs.makeDir("/aerofleet/tools")
  local f = fs.open("/aerofleet/tools/beacon.lua", "w"); f.write(res.readAll()); f.close(); res.close()
  f = fs.open("/startup.lua", "w"); f.write('shell.run("/aerofleet/tools/beacon.lua", "' .. id .. '")\n'); f.close()
  print("Yon isaretcisi kuruldu (bu bilgisayar id: " .. os.getComputerID() .. "). Yeniden baslatiliyor...")
  os.sleep(1)
  os.reboot()
  return
end

local function download(file)
  local url = BASE .. file
  local res, err = http.get(url)
  if not res then error("Indirilemedi: " .. url .. " (" .. tostring(err) .. ")", 0) end
  local body = res.readAll()
  res.close()
  local path = "/aerofleet/" .. file
  fs.makeDir(fs.getDir(path))
  local f = fs.open(path, "w"); f.write(body); f.close()
  print("  " .. file)
end

print("Aerofleet kuruluyor (" .. role .. ")...")
for _, f in ipairs(common) do download(f) end
for _, f in ipairs(role == "server" and serverFiles or deviceFiles) do download(f) end

if role == "device" then
  local preset = args[2] or "cargo"
  local vfile = "/aerofleet/vehicle.lua"
  if not fs.exists(vfile) then
    local src = "/aerofleet/presets/" .. preset .. ".lua"
    if not fs.exists(src) then error("On ayar yok: " .. preset, 0) end
    local f = fs.open(src, "r"); local body = f.readAll(); f.close()
    if args[3] then body = body:gsub('name = "[^"]*"', 'name = "' .. args[3] .. '"', 1) end
    f = fs.open(vfile, "w"); f.write(body); f.close()
    print("Arac ayari olusturuldu: " .. vfile)
  else
    print("Mevcut arac ayari korundu: " .. vfile)
  end
  local f = fs.open("/probe.lua", "w"); f.write('shell.run("/aerofleet/tools/probe.lua", ...)\n'); f.close()
end

local program = role == "server" and "/aerofleet/server.lua" or "/aerofleet/device.lua"
local f = fs.open("/startup.lua", "w")
f.write('shell.run("' .. program .. '")\n')
f.close()

if role == "device" then
  print("Simdi /aerofleet/vehicle.lua dosyasini duzenleyin (edit /aerofleet/vehicle.lua),")
  print("peripheral isimleri icin 'probe' calistirin, sonra 'reboot'.")
else
  print("Kurulum tamam. Yeniden baslatiliyor...")
  os.sleep(1)
  os.reboot()
end
