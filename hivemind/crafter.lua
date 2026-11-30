-- Hivemind crafter turtle (karakolun uretim ustasi).
--
-- Donanim: turtle + crafting table + ender modem.
-- Yerlesim:
--   ON (front)  : uretim giris sandigi  (karakol sunucusu malzemeyi buraya dizer)
--   UST (up)    : uretim cikis sandigi  (crafter urettigini buraya birakir)
--   ALT (down)  : dogum hucresi (bos). Yeni turtle buraya konur; bu hucreye bitisik bir
--                 disket surucusu olmali (yeni turtle programini oradan yukler).
-- Kullanim: crafter.lua <karakol adi>   (ilk seferde ad kaydedilir)
local cfg = require("lib.config")
local net = require("lib.net")
local Recipes = require("lib.recipes")

local CFG = "/hivemind/crafter.cfg"
local args = { ... }
local stationName = args[1]
if stationName then
  local f = fs.open(CFG, "w"); f.write(stationName); f.close()
elseif fs.exists(CFG) then
  local f = fs.open(CFG, "r"); stationName = f.readAll(); f.close()
end
if not stationName or stationName == "" then
  print("Kullanim: crafter.lua <karakol adi>")
  return
end

local station = nil
local busy = false

local function clearAll()
  for i = 1, 16 do
    if turtle.getItemCount(i) > 0 then
      turtle.select(i)
      if not turtle.dropUp() then return false, "cikis sandigi dolu" end
    end
  end
  turtle.select(1)
  return true
end

-- cells: { {cell=1..9, count=n}, ... } sirali. Sandiktaki yigin sirasi ayni.
local function craft(cells)
  local ok, why = clearAll()
  if not ok then return false, why end
  for _, c in ipairs(cells) do
    local slot = Recipes.GRID_SLOT[c.cell]
    turtle.select(slot)
    if not turtle.suck(c.count) then clearAll(); return false, "giris sandigi bos (hucre " .. c.cell .. ")" end
    if turtle.getItemCount(slot) ~= c.count then clearAll(); return false, "eksik malzeme (hucre " .. c.cell .. ")" end
  end
  turtle.select(16)
  local done = turtle.craft()
  if not done then clearAll(); return false, "tarif eslesmedi" end
  ok, why = clearAll()
  if not ok then return false, why end
  return true
end

-- Giris sandiginda: 1. yigin turtle, 2. yigin yakit
local function birth(fuel)
  local ok, why = clearAll()
  if not ok then return false, why end
  if turtle.detectDown() then return false, "dogum hucresi dolu" end
  turtle.select(1)
  if not turtle.suck(1) then return false, "turtle yok" end
  turtle.select(2)
  turtle.suck(fuel or 16)
  turtle.select(1)
  if not turtle.placeDown() then clearAll(); return false, "turtle yerlestirilemedi" end
  turtle.select(2)
  if turtle.getItemCount(2) > 0 then turtle.dropDown() end
  os.sleep(0.2)
  local turned = pcall(peripheral.call, "bottom", "turnOn")
  clearAll()
  if not turned then return false, "yeni turtle acilamadi" end
  return true
end

local function hello()
  net.broadcast({ t = "crafter_hello", station = stationName })
end

term.clear()
term.setCursorPos(1, 1)
print("== HIVEMIND CRAFTER #" .. os.getComputerID() .. " (karakol " .. stationName .. ") ==")
net.open()
if not turtle.craft then print("UYARI: crafting table takili degil!") end
hello()

local function loop()
  while true do
    local id, msg = net.receive(5)
    if not id then
      if not station then hello() end
    elseif type(msg) == "table" then
      if msg.t == "crafter_ok" and msg.station == stationName then
        if station ~= id then print("Karakol sunucusu: #" .. id) end
        station = id
      elseif msg.t == "hello_req" and msg.station == stationName then
        hello()
      elseif msg.t == "cft" and id == station and not busy then
        busy = true
        local ok, res, why = pcall(function()
          if msg.op == "craft" then return craft(msg.cells)
          elseif msg.op == "birth" then return birth(msg.fuel)
          elseif msg.op == "clear" then return clearAll() end
          return false, "bilinmeyen islem"
        end)
        if not ok then res, why = false, tostring(res) end
        net.send(id, { t = "cft_ack", id = msg.id, ok = res and true or false, why = why })
        print((msg.op or "?") .. ": " .. (res and "tamam" or ("HATA " .. tostring(why))))
        busy = false
      end
    end
  end
end

loop()
