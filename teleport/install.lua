-- Isinlanma / asansor kontrolcusu kurulumu
-- Kullanim:
--   wget run https://raw.githubusercontent.com/C47R4/ComputerCraft/main/teleport/install.lua teleport [dal]
-- Tek rol var ("teleport"); rol yazilmadan sadece dal da verilebilir.
local args = { ... }
if args[1] == "teleport" then table.remove(args, 1) end
local BRANCH = args[1] or "main"
local ROOT = "https://raw.githubusercontent.com/C47R4/ComputerCraft/" .. BRANCH .. "/"
local FILES = { { "teleport/teleport.lua", "/teleport.lua" } }

-- once hepsini indir; biri inmezse hicbir seyi degistirme
local bodies = {}
for i, f in ipairs(FILES) do
  local res, err = http.get(ROOT .. f[1])
  if not res then error("Indirilemedi: " .. f[1] .. " (" .. tostring(err) .. ")", 0) end
  bodies[i] = res.readAll()
  res.close()
end
for i, f in ipairs(FILES) do
  local h = fs.open(f[2], "w"); h.write(bodies[i]); h.close()
end
local h = fs.open("/startup.lua", "w")
h.write('shell.run("/teleport.lua")\n')
h.close()
print("teleport.lua kuruldu (acilista otomatik baslar).")
print("Simdi: teleport")
