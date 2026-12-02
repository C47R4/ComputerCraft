-- Hivemind karakol sunucusu.
--
-- Karakoldaki bilgisayarda calisir. Kurulum:
--   * Kablosuz/Ender modem (kontrolcuyle konusmak icin)
--   * Kablolu modem agi: tum sandiklar (nokta sandiklari + genel depo) bu aga bagli
--
-- Gorevi sadece su:
--   * Noktalarini (yakit / bosaltma) kontrolcuye bildirmek
--   * Bosaltma sandiklarindaki her esyaya bakmak: yakitsa yakit noktalarinin sandigina,
--     degilse genel depoya tasimak. (temizlik/ayiklama yapmaz)
--   Bir noktaya atanmamis her sandik genel depodur.
local U = require("lib.util")
local cfg = require("lib.config")
local net = require("lib.net")
local Outpost = require("lib.outpost")

local CFG_FILE = "/hivemind/station.cfg"
local S = { name = nil, dock = nil, dir = 0, points = {}, nextId = 1, floor = true }
local status = { fuel = 0, storageFree = 0, storageSlots = 0, pending = 0, moved = 0, warn = nil }
local controller = nil

---------------------------------------------------------------- kayit
local function save()
  local f = fs.open(CFG_FILE, "w")
  if not f then printError("Ayarlar kaydedilemedi (disk dolu?)"); return end
  f.write(textutils.serialize({ name = S.name, dock = S.dock, dir = S.dir, points = S.points, nextId = S.nextId, floor = S.floor }))
  f.close()
end

local function load()
  if not fs.exists(CFG_FILE) then return end
  local f = fs.open(CFG_FILE, "r")
  local d = textutils.unserialize(f.readAll())
  f.close()
  if type(d) == "table" then
    S.name, S.dock, S.dir, S.points, S.nextId = d.name, d.dock, d.dir or 0, d.points or {}, d.nextId or 1
    S.floor = d.floor ~= false
  end
end

---------------------------------------------------------------- sandiklar
local function isInventory(n)
  local types = { peripheral.getType(n) }
  for _, t in ipairs(types) do if t == "inventory" then return true end end
  local p = peripheral.wrap(n)
  return p ~= nil and type(p.list) == "function" and type(p.pushItems) == "function"
end

local function inventories()
  local r = {}
  for _, n in ipairs(peripheral.getNames()) do
    if isInventory(n) then r[#r + 1] = n end
  end
  table.sort(r)
  return r
end

-- Sandik: numara ('chests' listesindeki sira) ya da modem adi
local function resolveChest(a)
  local i = tonumber(a)
  if i then
    local list = inventories()
    if not list[i] then error("sandik #" .. a .. " yok ('chests' ile bakin)", 0) end
    return list[i]
  end
  return a
end

local function pointOfChest(n)
  for _, p in ipairs(S.points) do if p.chest == n then return p end end
  return nil
end

local function storageChests()
  local r = {}
  for _, n in ipairs(inventories()) do
    if not pointOfChest(n) then r[#r + 1] = n end
  end
  return r
end

local function fuelCount(chest)
  local inv = peripheral.wrap(chest)
  if not inv then return 0 end
  local n = 0
  for _, it in pairs(inv.list()) do
    if cfg.fuelItems[it.name] then n = n + it.count end
  end
  return n
end

-- bir slottaki esyayi hedef listesine sirayla dagit; tasinan miktari dondur
local function pushTo(inv, slot, count, targets)
  local moved = 0
  for _, t in ipairs(targets) do
    if moved >= count then break end
    local ok, n = pcall(inv.pushItems, t, slot, count - moved)
    if ok and n then moved = moved + n end
  end
  return moved
end

---------------------------------------------------------------- tasima
local function sortTick()
  local fuelTargets, depositChests = {}, {}
  for _, p in ipairs(S.points) do
    if p.type == "fuel" then fuelTargets[#fuelTargets + 1] = p.chest
    elseif p.type == "deposit" then depositChests[#depositChests + 1] = p.chest end
  end
  local storage = storageChests()
  local pending = 0
  status.warn = nil
  for _, dc in ipairs(depositChests) do
    local inv = peripheral.wrap(dc)
    if inv then
      for slot, it in pairs(inv.list()) do
        local moved = 0
        if cfg.fuelItems[it.name] then
          moved = pushTo(inv, slot, it.count, fuelTargets)        -- yakit -> yakit sandiklari
        end
        if moved < it.count then
          moved = moved + pushTo(inv, slot, it.count - moved, storage)   -- geri kalan -> genel depo
        end
        status.moved = status.moved + moved
        if moved < it.count then
          pending = pending + (it.count - moved)
          status.warn = "genel depo dolu"
        end
      end
    end
  end
  status.pending = pending
  -- durum
  local free, slots = 0, 0
  for _, n in ipairs(storage) do
    local inv = peripheral.wrap(n)
    local size = inv.size()
    local used = 0
    for _ in pairs(inv.list()) do used = used + 1 end
    slots = slots + size
    free = free + (size - used)
  end
  status.storageFree, status.storageSlots = free, slots
  local fuel = 0
  for _, p in ipairs(S.points) do
    if p.type == "fuel" then p.stock = fuelCount(p.chest); fuel = fuel + p.stock end
  end
  status.fuel = fuel
end

---------------------------------------------------------------- kontrolcu
local function announce()
  if not S.name or not S.dock then return end
  local pts = {}
  for _, p in ipairs(S.points) do
    pts[#pts + 1] = { id = p.id, type = p.type, pos = p.pos, side = p.side, stock = p.stock }
  end
  local msg = { t = "station", name = S.name, dock = S.dock, dir = S.dir, points = pts, status = status, floor = S.floor }
  if controller then net.send(controller, msg) else net.broadcast(msg) end
end

local function netLoop()
  while true do
    local id, msg = net.receive()
    if type(msg) == "table" and msg.t == "hello_req" then
      controller = id
      announce()
    end
  end
end

local function workLoop()
  while true do
    local ok, err = pcall(sortTick)
    if not ok then status.warn = tostring(err) end
    if not controller then controller = rednet.lookup(cfg.protocol, cfg.controllerHost) end
    announce()
    os.sleep(3)
  end
end

---------------------------------------------------------------- komut satiri
local HELP = [[
name <ad>                     karakol adi
dock <x> <y> <z>              serit baslangici (dock)
dir north|east|south|west     serit/park yonu
chests                        bagli sandiklar (numarali)
point add fuel|deposit <x> <y> <z> <up|down> <sandik>
   turtle'in duracagi hucre + sandigin o hucreye gore
   yonu + sandigin numarasi ya da adi (chests listesi)
point del <id>     points     status     exit
floor on|off       dock'un alti zemin: turtle'lar zemin
   katina sadece dock sutunundan girer (varsayilan on)
Noktalar seride bitisik olmali (sol, ust ya da alt),
dock'tan en az 1 blok ileride. Atanmamis sandiklar
genel depodur.]]

local function dockObj()
  return { pos = S.dock, dir = S.dir }
end

local CMDS = {}
CMDS.help = function() print(HELP) end
CMDS.name = function(a) S.name = a[1]; save(); print("Tamam") end
CMDS.dock = function(a)
  local x, y, z = tonumber(a[1]), tonumber(a[2]), tonumber(a[3])
  if not (x and y and z) then error("dock <x> <y> <z>", 0) end
  S.dock = { x = x, y = y, z = z }
  save(); print("Tamam")
end
CMDS.dir = function(a)
  local d = U.parseDir(a[1])
  if not d then error("yon: north/east/south/west", 0) end
  S.dir = d
  save(); print("Tamam")
end
CMDS.chests = function()
  for i, n in ipairs(inventories()) do
    local p = pointOfChest(n)
    local inv = peripheral.wrap(n)
    local used = 0
    for _ in pairs(inv.list()) do used = used + 1 end
    print(("%2d %-22s %-14s %d/%d"):format(i, n, p and (p.type .. " #" .. p.id) or "genel depo", used, inv.size()))
  end
end
CMDS.point = function(a)
  if a[1] == "add" then
    local kind = a[2]
    if kind ~= "fuel" and kind ~= "deposit" then error("tur: fuel | deposit", 0) end
    local x, y, z = tonumber(a[3]), tonumber(a[4]), tonumber(a[5])
    local side, chest = a[6], a[7]
    if not (x and y and z) or (side ~= "up" and side ~= "down") or not chest then
      error("point add fuel|deposit <x> <y> <z> <up|down> <sandik no>", 0)
    end
    chest = resolveChest(chest)
    if not S.dock then error("once dock ayarlayin", 0) end
    if not isInventory(chest) then error("sandik bulunamadi: " .. chest .. " ('chests' ile bakin)", 0) end
    if pointOfChest(chest) then error("bu sandik zaten bir noktada", 0) end
    local pos = { x = x, y = y, z = z }
    local j, why = Outpost.laneIndex(dockObj(), pos)
    if not j then error(why, 0) end
    S.points[#S.points + 1] = { id = S.nextId, type = kind, pos = pos, side = side, chest = chest }
    S.nextId = S.nextId + 1
    save(); announce()
    print("Nokta eklendi: #" .. (S.nextId - 1) .. " " .. kind .. " -> " .. chest .. " (serit " .. j .. ")")
  elseif a[1] == "del" then
    local id = tonumber(a[2])
    for i, p in ipairs(S.points) do
      if p.id == id then table.remove(S.points, i); save(); announce(); print("Silindi"); return end
    end
    error("nokta yok", 0)
  else
    error("point add|del", 0)
  end
end
CMDS.floor = function(a)
  if a[1] == "on" then S.floor = true elseif a[1] == "off" then S.floor = false
  else print("Zemin: " .. (S.floor and "on" or "off")); return end
  save(); announce(); print("Tamam")
end
CMDS.points = function()
  for _, p in ipairs(S.points) do
    print(("#%d %-7s %s %s %s%s"):format(p.id, p.type, U.key(p.pos), p.side, p.chest,
      p.stock and ("  yakit:" .. p.stock) or ""))
  end
end
CMDS.status = function()
  print("Karakol: " .. tostring(S.name) .. "  dock: " .. (S.dock and U.key(S.dock) or "-") .. " " .. U.dirName(S.dir))
  print("Kontrolcu: " .. tostring(controller) .. "   Zemin: " .. (S.floor and "on" or "off"))
  print(("Yakit stogu: %d   Genel depo: %d/%d bos slot"):format(status.fuel, status.storageFree, status.storageSlots))
  print(("Bekleyen: %d   Tasinan toplam: %d"):format(status.pending, status.moved))
  if status.warn then printError("Uyari: " .. status.warn) end
end

local running = true
CMDS.exit = function() running = false end

local function shellLoop()
  print("Karakol sunucusu. 'help' yazin.")
  local history = {}
  while running do
    term.setTextColor(colors.orange)
    write("karakol> ")
    term.setTextColor(colors.white)
    local line = read(nil, history)
    if line and line ~= "" then
      history[#history + 1] = line
      local args = U.split(line)
      local c = table.remove(args, 1)
      local f = CMDS[c]
      if not f then printError("Bilinmeyen komut. 'help'")
      else
        local ok, err = pcall(f, args)
        if not ok then printError(tostring(err)) end
      end
    end
  end
end

---------------------------------------------------------------- baslangic
term.clear()
term.setCursorPos(1, 1)
print("== HIVEMIND KARAKOL #" .. os.getComputerID() .. " ==")
load()
net.open()
if not S.name then print("Ilk kurulum: name, dock, dir, point add ... komutlari") end
parallel.waitForAny(shellLoop, netLoop, workLoop)
