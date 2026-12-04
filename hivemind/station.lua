-- Hivemind karakol sunucusu.
--
-- Karakoldaki bilgisayarda calisir. Kurulum:
--   * Kablosuz/Ender modem (kontrolcuyle konusmak icin)
--   * Kablolu modem agi: tum sandiklar (nokta sandiklari + genel depo) bu aga bagli
--
-- Karakol cizgilerden olusur (bkz. lib/outpost.lua): yol, park ve servis cizgileri.
-- Gorevi sadece su:
--   * Cizgilerini ve noktalarini (yakit / bosaltma, servis cizgilerinde) kontrolcuye bildirmek
--   * Bosaltma sandiklarindaki her esyaya bakmak: yakitsa yakit noktalarinin sandigina,
--     degilse genel depoya tasimak. (temizlik/ayiklama yapmaz)
--   Bir noktaya atanmamis her sandik genel depodur.
local U = require("lib.util")
local cfg = require("lib.config")
local net = require("lib.net")
local Outpost = require("lib.outpost")

local CFG_FILE = "/hivemind/station.cfg"
local S = { name = nil, lines = {}, entry = nil, nextLine = 1, points = {}, nextId = 1, floor = true }
local status = { fuel = 0, storageFree = 0, storageSlots = 0, pending = 0, moved = 0, warn = nil }
local controller = nil

---------------------------------------------------------------- kayit
local function save()
  local f = fs.open(CFG_FILE, "w")
  if not f then printError("Ayarlar kaydedilemedi (disk dolu?)"); return end
  f.write(textutils.serialize({ name = S.name, lines = S.lines, entry = S.entry, nextLine = S.nextLine,
    points = S.points, nextId = S.nextId, floor = S.floor }))
  f.close()
end

-- Eski ayar (dock + yon) -> cizgiler: dock'tan yone bir yol, sag yaninda park cizgisi,
-- her eski nokta icin 1 blokluk bir servis cizgisi.
local function migrate(d)
  if not d.dock then return end
  local h = U.DIRS[d.dir or 0]
  local rx, rz = -h.z, h.x
  local maxJ = 0
  for _, p in ipairs(S.points) do
    local j = (p.pos.x - d.dock.x) * h.x + (p.pos.z - d.dock.z) * h.z
    if j > maxJ then maxJ = j end
  end
  local len = math.min(Outpost.MAXLEN, math.max(32, maxJ + 2))
  S.lines = {
    { id = 1, kind = "road", pos = d.dock, dir = d.dir or 0, len = len },
    { id = 2, kind = "park", pos = { x = d.dock.x + h.x + rx, y = d.dock.y, z = d.dock.z + h.z + rz }, dir = d.dir or 0, len = len - 1 },
  }
  S.entry, S.nextLine = 1, 3
  local keep = {}
  for _, p in ipairs(S.points) do
    if U.eq(p.pos, d.dock) then
      print("Nokta #" .. p.id .. " giriste (yol hucresi) kaldi; silindi, servis cizgisine yeniden ekleyin")
    else
      S.lines[#S.lines + 1] = { id = S.nextLine, kind = "service", pos = p.pos, dir = d.dir or 0, len = 1 }
      S.nextLine = S.nextLine + 1
      keep[#keep + 1] = p
    end
  end
  S.points = keep
  print("Eski dock ayari cizgilere cevrildi ('lines' ile bakin)")
  save()
end

local function load()
  if not fs.exists(CFG_FILE) then return end
  local f = fs.open(CFG_FILE, "r")
  local d = textutils.unserialize(f.readAll())
  f.close()
  if type(d) == "table" then
    S.name, S.points, S.nextId = d.name, d.points or {}, d.nextId or 1
    S.lines, S.entry, S.nextLine = d.lines or {}, d.entry, d.nextLine or 1
    S.floor = d.floor ~= false
    if #S.lines == 0 then migrate(d) end
  end
end

---------------------------------------------------------------- cizgiler
local function lineById(id)
  for i, l in ipairs(S.lines) do if l.id == id then return l, i end end
  return nil
end

local function entryLine(lines)
  return Outpost.entryLine(lines or S.lines, S.entry)
end

-- Cizgi listesini (ve noktalari) dogrula
local function checkLines(lines, floor)
  local e = Outpost.entryLine(lines, S.entry)
  local ok, why = Outpost.check(lines, { floorY = (floor and e) and (e.pos.y - 1) or nil })
  if not ok then return false, why end
  for _, p in ipairs(S.points) do
    if not Outpost.serviceCellOf(lines, p.pos) then
      return false, "nokta #" .. p.id .. " " .. U.key(p.pos) .. " bir servis cizgisinde kalmiyor (once noktayi silin)"
    end
  end
  return true
end

-- Kontrolcunun gorecegi karakol (yerlesim hesabi icin)
local function outpostObj()
  local e = entryLine()
  return { pos = e and e.pos, dir = e and e.dir, lines = S.lines, entry = e and e.id, points = S.points }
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
  local e = entryLine()
  if not S.name or not e then return end
  local pts = {}
  for _, p in ipairs(S.points) do
    pts[#pts + 1] = { id = p.id, type = p.type, pos = p.pos, side = p.side, stock = p.stock }
  end
  -- dock/dir: giris (eski kontrolcu de anlasin diye)
  local msg = { t = "station", name = S.name, dock = e.pos, dir = e.dir, lines = S.lines, entry = e.id,
    points = pts, status = status, floor = S.floor }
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
line add road|park|service <x> <y> <z> <yon> <uzunluk>
   cizgi: baslangic blogu, yon (north/east/south/west),
   max uzunluk. yol her yere konur; park ve servis
   cizgileri bir yol cizgisine bitisik olmali.
line del <id>   line len <id> <n>   lines
entry <id>                    giris yolu (eski dock): bu yol
   cizgisinin baslangici; turtle'lar buradan girer/cikar
chests                        bagli sandiklar (numarali)
point add fuel|deposit <x> <y> <z> <up|down> <sandik>
   turtle'in duracagi hucre (bir servis cizgisinde) +
   sandigin o hucreye gore yonu + sandik no ya da adi
point del <id>     points     status     exit
floor on|off       girisin alti zemin: turtle'lar zemin
   katina sadece giris sutunundan girer (varsayilan on)
Atanmamis sandiklar genel depodur.]]

local CMDS = {}
CMDS.help = function() print(HELP) end
CMDS.name = function(a) S.name = a[1]; save(); print("Tamam") end
local function moved() error("dock/dir kalkti: cizgi kullanin (line add road <x> <y> <z> <yon> <uzunluk>; 'help')", 0) end
CMDS.dock, CMDS.dir = moved, moved

local function printLines()
  if #S.lines == 0 then print("Cizgi yok. line add road <x> <y> <z> <yon> <uzunluk>"); return end
  local e = entryLine()
  local L = Outpost.layout(outpostObj())
  local slotsOf = {}
  for _, sl in ipairs(L.slots) do slotsOf[sl.line] = (slotsOf[sl.line] or 0) + 1 end
  for _, l in ipairs(S.lines) do
    local extra = ""
    if e and l.id == e.id then extra = "  GIRIS"
    elseif l.kind == "park" then extra = "  park yeri: " .. (slotsOf[l.id] or 0)
    elseif l.kind == "service" then
      local n = 0
      for _, p in ipairs(S.points) do if Outpost.serviceCellOf({ l }, p.pos) then n = n + 1 end end
      extra = "  nokta: " .. n
    end
    print(Outpost.lineText(l) .. extra)
  end
  print(("Toplam park yeri: %d  hizmet noktasi: %d"):format(#L.slots, #L.points))
  for _, b in ipairs(L.bad) do printError("Uyari: " .. b) end
end

CMDS.lines = printLines
CMDS.line = function(a)
  local sub = a[1]
  if sub == "add" then
    local kind = Outpost.KIND_PARSE[tostring(a[2]):lower()]
    local x, y, z = tonumber(a[3]), tonumber(a[4]), tonumber(a[5])
    local d, len = U.parseDir(a[6]), tonumber(a[7])
    if not (kind and x and y and z and d and len) then
      error("line add road|park|service <x> <y> <z> <north|east|south|west> <uzunluk>", 0)
    end
    if #S.lines == 0 and kind ~= "road" then error("ilk cizgi bir yol (road) olmali", 0) end
    local l = { id = S.nextLine, kind = kind, pos = { x = x, y = y, z = z }, dir = d, len = math.floor(len) }
    local list = {}
    for _, o in ipairs(S.lines) do list[#list + 1] = o end
    list[#list + 1] = l
    local ok, why = checkLines(list, S.floor)
    if not ok then error(why, 0) end
    S.lines = list
    S.nextLine = S.nextLine + 1
    if kind == "road" and not S.entry then S.entry = l.id end
    save(); announce()
    print("Cizgi eklendi: " .. Outpost.lineText(l) .. ((S.entry == l.id) and "  (GIRIS)" or ""))
  elseif sub == "del" then
    local id = tonumber(a[2])
    local l, i = lineById(id)
    if not l then error("cizgi yok", 0) end
    local list = {}
    for j, o in ipairs(S.lines) do if j ~= i then list[#list + 1] = o end end
    local entry = S.entry
    if S.entry == id then S.entry = nil end
    local ok, why = checkLines(list, S.floor)
    if not ok then S.entry = entry; error(why, 0) end
    S.lines = list
    if not S.entry then local e = entryLine(); S.entry = e and e.id end
    save(); announce()
    print("Silindi" .. ((entry == id) and ("; yeni giris: " .. tostring(S.entry)) or ""))
  elseif sub == "len" then
    local id, n = tonumber(a[2]), tonumber(a[3])
    local l = lineById(id)
    if not (l and n) then error("line len <id> <uzunluk>", 0) end
    local old = l.len
    l.len = math.floor(n)
    local ok, why = checkLines(S.lines, S.floor)
    if not ok then l.len = old; error(why, 0) end
    save(); announce()
    print("Tamam: " .. Outpost.lineText(l))
  else
    error("line add|del|len  (liste: lines)", 0)
  end
end
CMDS.entry = function(a)
  local l = lineById(tonumber(a[1]))
  if not (l and l.kind == "road") then error("entry <yol cizgisi id>", 0) end
  local old = S.entry
  S.entry = l.id
  local ok, why = checkLines(S.lines, S.floor)
  if not ok then S.entry = old; error(why, 0) end
  save(); announce()
  print("Giris: " .. Outpost.lineText(l))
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
    if not entryLine() then error("once bir yol cizgisi ekleyin (line add road ...)", 0) end
    if not isInventory(chest) then error("sandik bulunamadi: " .. chest .. " ('chests' ile bakin)", 0) end
    if pointOfChest(chest) then error("bu sandik zaten bir noktada", 0) end
    local pos = { x = x, y = y, z = z }
    local l = Outpost.serviceCellOf(S.lines, pos)
    if not l then error("nokta bir servis cizgisinin hucresinde olmali ('lines' ile bakin)", 0) end
    for _, p in ipairs(S.points) do
      if U.eq(p.pos, pos) then error("bu hucrede zaten nokta #" .. p.id .. " var", 0) end
    end
    local probe = outpostObj()
    probe.points = { { id = 0, type = kind, pos = pos } }
    if #Outpost.layout(probe).points ~= 1 then error("bu hucre girise bagli bir yol hucresine bitisik degil", 0) end
    S.points[#S.points + 1] = { id = S.nextId, type = kind, pos = pos, side = side, chest = chest }
    S.nextId = S.nextId + 1
    save(); announce()
    print("Nokta eklendi: #" .. (S.nextId - 1) .. " " .. kind .. " -> " .. chest .. " (servis cizgisi #" .. l.id .. ")")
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
  local v
  if a[1] == "on" then v = true elseif a[1] == "off" then v = false
  else print("Zemin: " .. (S.floor and "on" or "off")); return end
  if v then
    local ok, why = checkLines(S.lines, true)
    if not ok then error(why, 0) end
  end
  S.floor = v
  save(); announce(); print("Tamam")
end
CMDS.points = function()
  for _, p in ipairs(S.points) do
    print(("#%d %-7s %s %s %s%s"):format(p.id, p.type, U.key(p.pos), p.side, p.chest,
      p.stock and ("  yakit:" .. p.stock) or ""))
  end
end
CMDS.status = function()
  local e = entryLine()
  print("Karakol: " .. tostring(S.name) .. "  giris: " .. (e and (U.key(e.pos) .. " " .. U.dirName(e.dir)) or "-")
    .. "  cizgi: " .. #S.lines)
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
do
  local ok, why = checkLines(S.lines, S.floor)
  if #S.lines > 0 and not ok then printError("Cizgi uyarisi: " .. tostring(why)) end
end
net.open()
if not S.name then print("Ilk kurulum: name, line add ..., point add ... komutlari ('help')") end
parallel.waitForAny(shellLoop, netLoop, workLoop)
