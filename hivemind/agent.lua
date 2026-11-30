-- Hivemind turtle ajani (miner ve chunk loader icin ortak program).
-- Kontrolcuden komut alir, uygular, konumunu/yakitini ve gordugu her blogu bildirir.
local U = require("lib.util")
local cfg = require("lib.config")
local net = require("lib.net")
local Nav = require("lib.nav")

local ABORT = "__hm_abort__"

local A = {
  kind = "miner",
  controller = nil,
  next = nil,          -- bekleyen komut (gelince mevcut komut iptal edilir)
  lastAccepted = 0,
  lastDone = 0,
  state = "boot",
  buf = {},
  urgent = false,
  full = false,
  ores = 0,
  mined = 0,
  swarm = nil,
  slot = nil,
}

---------------------------------------------------------------- yardimcilar
local function detectKind()
  if fs.exists("/hivemind/kind.txt") then
    local f = fs.open("/hivemind/kind.txt", "r")
    local k = f.readAll():gsub("%s", "")
    f.close()
    if k ~= "" then return k end
  end
  for _, side in ipairs({ "left", "right" }) do
    local t = peripheral.getType(side)
    if t and tostring(t):lower():find("chunk") then return "loader" end
  end
  local label = (os.getComputerLabel() or ""):lower()
  if label:find("loader") then return "loader" end
  return "miner"
end

local function send(msg)
  if A.controller then net.send(A.controller, msg) end
end

local function flush()
  if #A.buf == 0 then return end
  send({ t = "scan", b = A.buf })
  A.buf = {}
  A.urgent = false
end

local function countEmpty()
  local n = 0
  for i = 1, 16 do if turtle.getItemCount(i) == 0 then n = n + 1 end end
  return n
end

local function fuelItemCount()
  local n = 0
  for i = 1, 16 do
    local d = turtle.getItemDetail(i)
    if d and cfg.fuelItems[d.name] then n = n + d.count end
  end
  return n
end

local function refuelTo(target)
  for i = 1, 16 do
    if Nav.fuel() >= target then break end
    local d = turtle.getItemDetail(i)
    if d and cfg.fuelItems[d.name] then
      turtle.select(i)
      while Nav.fuel() < target and turtle.getItemCount(i) > 0 do
        if not turtle.refuel(1) then break end
      end
    end
  end
  turtle.select(1)
end

local function dropJunk()
  for i = 1, 16 do
    local d = turtle.getItemDetail(i)
    if d and cfg.junkSet[d.name] then
      turtle.select(i)
      if not turtle.dropDown() then turtle.dropUp() end
    end
  end
  turtle.select(1)
end

local function dumpToChest()
  local slot
  for i = 1, 16 do
    local d = turtle.getItemDetail(i)
    if d and cfg.dumpChests[d.name] then slot = i; break end
  end
  if not slot then return false end
  if turtle.detectUp() and not turtle.digUp() then return false end
  turtle.select(slot)
  if not turtle.placeUp() then turtle.select(1); return false end
  for i = 1, 16 do
    local d = turtle.getItemDetail(i)
    if d and not cfg.fuelItems[d.name] and not cfg.dumpChests[d.name] then
      turtle.select(i)
      turtle.dropUp()
    end
  end
  turtle.select(slot)
  turtle.digUp()
  turtle.select(1)
  return true
end

local function upkeep()
  if A.kind == "loader" then
    -- esik altina dusmeden yakma: fazlasi zincirdeki diger loaderlara aktarilir
    if Nav.fuel() < cfg.loaderRefuelAt then refuelTo(cfg.loaderFuelTarget) end
    return
  end
  if Nav.fuel() < cfg.minerRefuelAt then refuelTo(cfg.minerFuelTarget) end
  if countEmpty() < 2 then
    dropJunk()
    if countEmpty() < 2 then dumpToChest() end
    A.full = countEmpty() < 1
  else
    A.full = false
  end
end

local function hasInventory(side)
  local types = { peripheral.getType(side) }
  for _, t in ipairs(types) do
    t = tostring(t)
    if t == "inventory" or t:find("chest") or t:find("barrel") then return true end
  end
  return false
end

local function status(t)
  local f = Nav.fuel()
  return {
    t = t or "hb", kind = A.kind, label = os.getComputerLabel(),
    pos = Nav.pos, dir = Nav.dir, fuel = (f == math.huge) and 999999 or f,
    fuelItems = fuelItemCount(), free = countEmpty(), full = A.full,
    state = A.state, lastDone = A.lastDone, ores = A.ores, mined = A.mined,
  }
end

---------------------------------------------------------------- Nav kancalari
Nav.check = function()
  if A.next then error(ABORT, 0) end
end

Nav.report = function(p, name)
  local s = U.short(name)
  A.buf[#A.buf + 1] = { p.x, p.y, p.z, s }
  if U.isOre(s, cfg) then A.urgent = true end
  if #A.buf >= 48 or A.urgent then flush() end
end

Nav.onDig = function(name)
  A.mined = A.mined + 1
  if U.isOre(name, cfg) then A.ores = A.ores + 1 end
end

Nav.afterMove = function()
  if Nav.moves % cfg.gpsResync == 0 then
    local p = Nav.locate(1)
    if p and not U.eq(p, Nav.pos) then
      print("GPS duzeltmesi: " .. U.key(Nav.pos) .. " -> " .. U.key(p))
      Nav.pos = p
    end
  end
  upkeep()
end

---------------------------------------------------------------- komutlar
local CMD = {}

local function face(d)
  if d ~= nil then
    Nav.turnTo(d)
    Nav.look("f")
  end
end

CMD["goto"] = function(c)
  local ok, why
  if A.kind == "loader" then
    if c.path and #c.path > 0 then
      ok, why = Nav.followPath(c.path)
      if ok and not U.eq(Nav.pos, c.pos) then ok, why = Nav.goTo(c.pos) end
    else
      ok, why = Nav.goTo(c.pos)
    end
  else
    ok, why = Nav.goTo(c.pos, c.order)
  end
  if ok then
    face(c.face)
    if c.side then Nav.scanSide(c.side) end
  end
  return ok, why
end

-- Bir hedefin (ornegin bir loaderin) yanina git
CMD.approach = function(c)
  local best, bd
  for _, m in ipairs({ { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, 1, 0 }, { 0, -1, 0 } }) do
    local p = { x = c.pos.x + m[1], y = c.pos.y + m[2], z = c.pos.z + m[3] }
    local d = U.manhattan(p, Nav.pos)
    if not bd or d < bd then best, bd = p, d end
  end
  return Nav.goTo(best)
end

-- Damar kazma: cevhere git, komsu cevherleri derinlik oncelikli takip et, geri don
CMD.vein = function(c)
  local b = c.bounds
  local function allowed(p)
    if p.y <= cfg.minY then return false end
    if not b then return true end
    return p.x >= b.x1 and p.x <= b.x2 and p.z >= b.z1 and p.z <= b.z2 and p.y >= b.y1 and p.y <= b.y2
  end
  local ok, why = Nav.goTo(c.ore)
  if not ok then return false, why end

  local visited = { [U.key(c.ore)] = true }
  local stack = {}
  local count = 1
  local max = c.max or 64

  local function nameAt(m, d)
    local p = Nav.offset(m, nil, d)
    local cached = Nav.seen[U.key(p)]
    if cached ~= nil then return cached, p end
    if m == "f" then Nav.turnTo(d) end
    local n = Nav.look(m)
    return n or "air", p
  end

  local function findNext()
    for _, m in ipairs({ "u", "d" }) do
      local n, p = nameAt(m)
      if not visited[U.key(p)] and allowed(p) and U.isOre(n, cfg) then return p end
    end
    for i = 0, 3 do
      local d = (Nav.dir + i) % 4
      local n, p = nameAt("f", d)
      if not visited[U.key(p)] and allowed(p) and U.isOre(n, cfg) then return p end
    end
    return nil
  end

  while true do
    Nav.check()
    local nxt = (count < max) and findNext() or nil
    if nxt then
      visited[U.key(nxt)] = true
      stack[#stack + 1] = U.copyPos(Nav.pos)
      if Nav.stepTo(nxt) then count = count + 1 else stack[#stack] = nil end
    else
      local back = table.remove(stack)
      if not back then break end
      Nav.stepTo(back)
    end
  end
  return true, count
end

-- Arkadaki turtle'a (loader) yakit ver
CMD.feed = function(c)
  local d0 = Nav.dir
  Nav.turnTo(d0 + 2)
  local given = 0
  local has, data = turtle.inspect()
  if has and Nav.isTurtle(data.name) then
    for i = 1, 16 do
      if given >= (c.count or 16) then break end
      local d = turtle.getItemDetail(i)
      if d and cfg.fuelItems[d.name] then
        turtle.select(i)
        local n = math.min(d.count, (c.count or 16) - given)
        if turtle.drop(n) then given = given + n end
      end
    end
    turtle.select(1)
  end
  Nav.turnTo(d0)
  return given > 0, given
end

-- Park et, altta sandik varsa yuku bosalt (1 stak yakit tutar)
CMD.park = function(c)
  local ok, why = CMD["goto"](c)
  if not ok then return false, why end
  if hasInventory("bottom") then
    local kept = 0
    for i = 1, 16 do
      local d = turtle.getItemDetail(i)
      if d then
        if cfg.fuelItems[d.name] and kept < 64 then
          kept = kept + d.count
        elseif not cfg.dumpChests[d.name] then
          turtle.select(i)
          turtle.dropDown()
        end
      end
    end
    turtle.select(1)
  end
  return true
end

CMD.stop = function() return true end

CMD.calibrate = function() return Nav.calibrate() end

local function runCmd(c)
  local f = CMD[c.op]
  if not f then return false, "bilinmeyen komut: " .. tostring(c.op) end
  return f(c)
end

---------------------------------------------------------------- gorevler
local function executor()
  while true do
    if A.next then
      local c = A.next
      A.next = nil
      A.state = c.op
      local ok, r1, r2 = pcall(runCmd, c)
      local res
      if not ok then
        if r1 == ABORT then res = { ok = false, why = "aborted" }
        else res = { ok = false, why = tostring(r1) }; print("Hata: " .. tostring(r1)) end
      else
        res = { ok = r1 ~= false, why = r2 }
      end
      A.lastDone = c.id
      A.state = "idle"
      flush()
      send({ t = "ack", id = c.id, ok = res.ok, why = res.why, pos = Nav.pos, dir = Nav.dir })
      pcall(upkeep)
    else
      os.pullEvent("hm_wake")
    end
  end
end

local function receiver()
  while true do
    local id, msg = net.receive()
    if type(msg) == "table" then
      if msg.t == "hello_req" then
        A.controller = id
        send(status("hello"))
      elseif id == A.controller then
        if msg.t == "cmd" then
          if msg.id > A.lastAccepted then
            A.lastAccepted = msg.id
            A.next = msg
            os.queueEvent("hm_wake")
          end
        elseif msg.t == "role" then
          A.swarm, A.slot = msg.swarm, msg.slot
          if msg.swarm and msg.slot then
            os.setComputerLabel("hm-" .. msg.swarm .. "-" .. msg.slot)
          end
        elseif msg.t == "ping" then
          send(status())
        end
      end
    end
  end
end

local function heartbeat()
  while true do
    flush()
    send(status())
    os.sleep(cfg.heartbeat)
  end
end

local function screen()
  while true do
    term.clear()
    term.setCursorPos(1, 1)
    print("== HIVEMIND " .. A.kind:upper() .. " #" .. os.getComputerID() .. " ==")
    print("Suru : " .. tostring(A.swarm) .. " / " .. tostring(A.slot))
    print("Konum: " .. (Nav.pos and U.key(Nav.pos) or "?") .. " " .. U.dirName(Nav.dir))
    print("Yakit: " .. tostring(Nav.fuel()))
    print("Durum: " .. A.state)
    print("Kazilan: " .. A.mined .. "  Cevher: " .. A.ores)
    print("Kontrolcu: " .. tostring(A.controller))
    os.sleep(2)
  end
end

---------------------------------------------------------------- baslangic
term.clear()
term.setCursorPos(1, 1)
print("Hivemind ajani basliyor...")
net.open()
A.kind = detectKind()
Nav.canDig = (A.kind ~= "loader")
print("Tur: " .. A.kind)

if Nav.fuel() < 10 then refuelTo(200) end
local ok, why = Nav.calibrate()
while not ok do
  print("Kalibrasyon hatasi: " .. tostring(why) .. " (5 sn sonra tekrar)")
  os.sleep(5)
  if Nav.fuel() < 10 then refuelTo(200) end
  ok, why = Nav.calibrate()
end
print("Konum: " .. U.key(Nav.pos) .. " yon: " .. U.dirName(Nav.dir))

while not A.controller do
  A.controller = rednet.lookup(cfg.protocol, cfg.controllerHost)
  if not A.controller then print("Kontrolcu araniyor..."); os.sleep(2) end
end
send(status("hello"))
A.state = "idle"

parallel.waitForAny(receiver, executor, heartbeat, screen)
