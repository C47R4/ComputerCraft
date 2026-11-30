-- PocketOS kurulum betigi
-- Kullanim (Advanced Pocket Computer'da):
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/pocketos/install.lua
local BRANCH = "main"
local BASE = "https://raw.githubusercontent.com/C47R4/ComputerCraft/" .. BRANCH .. "/pocketos/"

-- Yeni uygulama eklenince dosyalarini buraya yaz
local FILES = {
  "os.lua",
  "apps/clock/info.lua",
  "apps/clock/main.lua",
}

local function download(file)
  local url = BASE .. file
  local res, err = http.get(url)
  if not res then error("Indirilemedi: " .. url .. " (" .. tostring(err) .. ")", 0) end
  local body = res.readAll()
  res.close()
  local path = "/pocketos/" .. file
  fs.makeDir(fs.getDir(path))
  local f = fs.open(path, "w")
  f.write(body)
  f.close()
  print("  " .. file)
end

if not pocket then print("Uyari: bu bir pocket computer degil.") end
print("PocketOS kuruluyor...")
for _, f in ipairs(FILES) do download(f) end

local f = fs.open("/startup.lua", "w")
f.write('shell.run("/pocketos/os.lua")\n')
f.close()

print("Kurulum tamam. Yeniden baslatiliyor...")
os.sleep(1)
os.reboot()
