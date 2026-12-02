-- Hivemind turtle ajani (miner ve chunk loader icin ortak program).
-- Kontrolcuden komut alir, uygular, konumunu/yakitini ve gordugu her blogu bildirir.
local U = require("lib.util")
local cfg = require("lib.config")
local net = require("lib.net")
local Nav = require("lib.nav")
local Blocks = require("lib.blocks")

local ABORT = "__hm_abort__"
local LISTS_FILE = "/hivemind/lists.dat"
local LEARN_FILE = "/hivemind/learned.dat"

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
  dropped = 0,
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

---------------------------------------------------------------- envanter
-- Envanterin bir modeli tutulur; her karede 16 slot taranmaz.
-- Kazma oncesi bos bir "is slotu" secilir; kirilan blok bilindigi icin dusen esya
-- o slota gelir ve hemen siniflandirilir:
--   junk  -> aninda yere atilir
--   focus/good/yakit -> ayni esyanin yiginina eklenir
-- Kacan bir sey olursa periyodik envanter kontrolu (invCheckEvery) toplar.
local Inv = { name = {}, count = {}, work = nil, since = 0 }

function Inv.refresh(i)
  local d = turtle.getItemDetail(i)
  Inv.name[i] = d and d.name or nil
  Inv.count[i] = d and d.count or 0
  return d
end

function Inv.scan()
  for i = 1, 16 do Inv.refresh(i) end
  Inv.since = 0
end

function Inv.empties()
  local n = 0
  for i = 1, 16 do if (Inv.count[i] or 0) == 0 then n = n + 1 end end
  return n
end

function Inv.total()
  local n = 0
  for i = 1, 16 do n = n + (Inv.count[i] or 0) end
  return n
end

-- Ayni esyanin yarim yiginlarini birlestir (sondaki yiginlar ondekilere aktarilir)
function Inv.compact()
  local moved = false
  for i = 16, 2, -1 do
    local n = Inv.name[i]
    if n and (Inv.count[i] or 0) > 0 then
      for j = 1, i - 1 do
        if Inv.name[j] == n and turtle.getItemSpace(j) > 0 then
          turtle.select(i)
          if turtle.transferTo(j) then moved = true end
          Inv.refresh(j)
          if not Inv.refresh(i) then break end
        end
      end
    end
  end
  if moved then
    if Inv.work and turtle.getItemCount(Inv.work) ~= 0 then Inv.work = nil end
    turtle.select(Inv.work or 1)
  end
  return moved
end

-- Model bozulmus mu? (sadece sayilar, ucuz)
function Inv.quickCheck()
  local n = 0
  for i = 1, 16 do n = n + turtle.getItemCount(i) end
  if n ~= Inv.total() then Inv.scan() end
end

local function classify(item)
  if not item then return nil end
  if cfg.fuelItems[item] then return "fuel" end
  if cfg.dumpChests[item] then return "keep" end
  return Blocks.itemClass(item)
end

local function fuelItemCount()
  local n = 0
  for i = 1, 16 do
    if Inv.name[i] and cfg.fuelItems[Inv.name[i]] then n = n + Inv.count[i] end
  end
  return n
end

local function dropSlot(i)
  turtle.select(i)
  if not turtle.dropDown() then
    if not turtle.dropUp() then turtle.drop() end
  end
  Inv.refresh(i)
end

local function refuelTo(target)
  for i = 1, 16 do
    if Nav.fuel() >= target then break end
    if Inv.name[i] and cfg.fuelItems[Inv.name[i]] then
      turtle.select(i)
      while Nav.fuel() < target and turtle.getItemCount(i) > 0 do
        if not turtle.refuel(1) then break end
      end
      Inv.refresh(i)
    end
  end
  Inv.compact()
  turtle.select(1)
end

local function dumpToChest()
  local slot
  for i = 1, 16 do
    if Inv.name[i] and cfg.dumpChests[Inv.name[i]] then slot = i; break end
  end
  if not slot then return false end
  if Nav.isFloor(Nav.offset("u")) then return false end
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
  Inv.scan()
  return true
end

-- Kazmadan once: bos is slotunu sec (model ipucu + tek slot dogrulama)
local function beforeDig(block)
  if A.kind ~= "miner" then return end
  local w = Inv.work
  if w and turtle.getItemCount(w) ~= 0 then Inv.refresh(w); w = nil end
  if not w then
    for i = 16, 1, -1 do
      if (Inv.count[i] or 0) == 0 then
        if turtle.getItemCount(i) == 0 then w = i; break end
        Inv.refresh(i)
      end
    end
    Inv.work = w
  end
  if w then turtle.select(w) end
end

-- Kazdiktan sonra: is slotuna dusen esyayi tahmine gore isle
local function afterDig(block)
  A.mined = A.mined + 1
  if Blocks.isFocus(block) then A.ores = A.ores + 1 end
  local w = Inv.work
  if A.kind ~= "miner" or not w then return end
  local d = Inv.refresh(w)
  if not d then return end
  Blocks.learn(block, d.name)
  local bc, ic = Blocks.classOf(block), classify(d.name)
  local cls
  if bc == "focus" or ic == "focus" then cls = "focus"
  elseif bc == "good" or ic == "good" then cls = "good"
  elseif ic == "fuel" or ic == "keep" then cls = ic
  else cls = "junk" end
  if cls == "junk" then
    dropSlot(w)
    A.dropped = A.dropped + d.count
    return
  end
  -- degerli: ayni esyanin mevcut yiginina aktar
  for i = 1, 16 do
    if i ~= w and Inv.name[i] == d.name and (Inv.count[i] or 0) < 64 then
      turtle.select(w)
      turtle.transferTo(i)
      Inv.refresh(i)
      if Inv.refresh(w) == nil then break end
    end
  end
  if (Inv.count[w] or 0) > 0 then Inv.work = nil end   -- yeni yigin oldu, baska is slotu sec
end

-- Periyodik envanter kontrolu
local function inventoryCheck()
  Inv.scan()
  for i = 1, 16 do
    if Inv.name[i] and classify(Inv.name[i]) == "junk" then
      A.dropped = A.dropped + Inv.count[i]
      dropSlot(i)
    end
  end
  Inv.compact()
  if Inv.empties() == 0 then
    if not dumpToChest() then
      -- tamamen dolu: once fazla yakit, sonra en kucuk "good" yigini at
      local fuelSeen, pick, pc = false, nil, nil
      for i = 1, 16 do
        local c = classify(Inv.name[i])
        if c == "fuel" then
          if fuelSeen and (not pc or Inv.count[i] < pc) then pick, pc = i, Inv.count[i] end
          fuelSeen = true
        end
      end
      if not pick then
        for i = 1, 16 do
          if classify(Inv.name[i]) == "good" and (not pc or Inv.count[i] < pc) then pick, pc = i, Inv.count[i] end
        end
      end
      if pick then A.dropped = A.dropped + Inv.count[pick]; dropSlot(pick) end
    end
  end
  local focusSlots = 0
  for i = 1, 16 do if classify(Inv.name[i]) == "focus" then focusSlots = focusSlots + 1 end end
  A.full = Inv.empties() == 0 or focusSlots >= 15
  turtle.select(Inv.work or 1)
end

local function upkeep()
  if A.kind == "loader" then
    Inv.quickCheck()
    -- esik altina dusmeden yakma: fazlasi zincirdeki diger loaderlara aktarilir
    if Nav.fuel() < cfg.loaderRefuelAt then refuelTo(cfg.loaderFuelTarget) end
    return
  end
  if Nav.fuel() < cfg.minerRefuelAt then refuelTo(cfg.minerFuelTarget) end
  Inv.since = Inv.since + 1
  if Inv.since >= cfg.invCheckEvery or Inv.empties() == 0 then inventoryCheck() end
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
    t = t or "hb", ver = 5, kind = A.kind, label = os.getComputerLabel(),
    pos = Nav.pos, dir = Nav.dir, fuel = (f == math.huge) and 999999 or f,
    fuelItems = fuelItemCount(), free = Inv.empties(), full = A.full,
    state = A.state, lastDone = A.lastDone, ores = A.ores, mined = A.mined, dropped = A.dropped,
  }
end

---------------------------------------------------------------- Nav kancalari
Nav.check = function()
  if A.next then error(ABORT, 0) end
end

Nav.report = function(p, name)
  local s = U.short(name)
  A.buf[#A.buf + 1] = { p.x, p.y, p.z, s }
  if Blocks.isFocus(s) then A.urgent = true end
  if #A.buf >= 48 or A.urgent then flush() end
end

Nav.onBlocked = function(target)
  send({ t = "blocked", pos = Nav.pos, target = target, kind = A.kind })
end

Nav.pollYield = function()
  local r = A.yieldReq
  if r and os.clock() - r.at < 12 then
    A.yieldReq = nil
    print("Yol veriliyor...")
    Nav.yield(r.avoid)
  end
end

Nav.beforeDig = beforeDig
Nav.onDig = afterDig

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
    -- ara noktalar (her turtle kendi katinda seyahat eder, yollar kesismez)
    for _, wp in ipairs(c.via or {}) do
      local okv, whyv = Nav.goTo(wp)
      if not okv and whyv == "fuel" then return false, whyv end
    end
    if c.path and #c.path > 0 then
      -- miner: verilen yolu izle (gerekirse kazar), sonra kalan mesafeyi git
      ok, why = Nav.followPath(c.path)
      if not ok then ok, why = Nav.goTo(c.pos, c.order) end
    end
    if not U.eq(Nav.pos, c.pos) then ok, why = Nav.goTo(c.pos, c.order) else ok = true end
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
    if p.y <= cfg.minY or Nav.isFloor(p) then return false end
    if not b then return true end
    return p.x >= b.x1 and p.x <= b.x2 and p.z >= b.z1 and p.z <= b.z2 and p.y >= b.y1 and p.y <= b.y2
  end
  -- kontrolcunun verdigi yol (diger turtle'larin etrafindan) varsa once onu izle
  if c.path and #c.path > 0 then Nav.followPath(c.path) end
  local ok, why = true, nil
  if not U.eq(Nav.pos, c.ore) then ok, why = Nav.goTo(c.ore) end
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
      if not visited[U.key(p)] and allowed(p) and Blocks.isFocus(n) then return p end
    end
    for i = 0, 3 do
      local d = (Nav.dir + i) % 4
      local n, p = nameAt("f", d)
      if not visited[U.key(p)] and allowed(p) and Blocks.isFocus(n) then return p end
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

-- Yanindaki turtle'a yakit ver. c.dir: yon (0-3) | "up" | "down" | nil (arkadaki, loader zinciri)
CMD.feed = function(c)
  local d0 = Nav.dir
  local inspect, drop = turtle.inspect, turtle.drop
  if c.dir == "up" then inspect, drop = turtle.inspectUp, turtle.dropUp
  elseif c.dir == "down" then inspect, drop = turtle.inspectDown, turtle.dropDown
  else Nav.turnTo(type(c.dir) == "number" and c.dir or d0 + 2) end
  local given = 0
  local has, data = inspect()
  if has and Nav.isTurtle(data.name) then
    for i = 1, 16 do
      if given >= (c.count or 16) then break end
      local d = turtle.getItemDetail(i)
      if d and cfg.fuelItems[d.name] then
        turtle.select(i)
        local n = math.min(d.count, (c.count or 16) - given)
        if drop(n) then given = given + n end
      end
    end
    turtle.select(1)
  end
  Nav.turnTo(d0)
  Inv.scan()
  Inv.compact()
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
    Inv.scan()
  end
  return true
end

-- Karakol hizmeti (dock'tayken): alttaki sandiga malzemeyi birak, ustteki sandiktan yakit al
local SIDES = {
  up = { drop = turtle.dropUp, suck = turtle.suckUp, per = "top" },
  down = { drop = turtle.dropDown, suck = turtle.suckDown, per = "bottom" },
  front = { drop = turtle.drop, suck = turtle.suck, per = "front" },
}

local function firstEmpty()
  for i = 1, 16 do if (Inv.count[i] or 0) == 0 then return i end end
  return nil
end

CMD.service = function(c)
  Inv.scan()
  local dep = SIDES[c.depositSide or "down"]
  local fu = SIDES[c.fuelSide or "up"]
  local keep = c.keepFuel or 16
  local deposited, kept = 0, 0
  -- 1) bosalt: yakit (keep kadar) ve bosaltma sandiklari haric her sey
  if c.deposit ~= false and hasInventory(dep.per) then
    for i = 1, 16 do
      local n = Inv.name[i]
      if n then
        local give = false
        if cfg.fuelItems[n] then
          if kept + Inv.count[i] > keep then give = true else kept = kept + Inv.count[i] end
        elseif not cfg.dumpChests[n] then
          give = true
        end
        if give then
          turtle.select(i)
          local before = Inv.count[i]
          dep.drop()
          Inv.refresh(i)
          deposited = deposited + (before - Inv.count[i])
        end
      end
    end
  end
  -- 2) yakit al: ustteki sandiktan cek, hedefe kadar yak
  local got = 0
  if c.fuel ~= false and hasInventory(fu.per) then
    local guard = 0
    while Nav.fuel() < (c.fuelTarget or cfg.outpostMinerFuel) and guard < 64 do
      guard = guard + 1
      local slot = firstEmpty()
      if not slot then break end
      turtle.select(slot)
      if not fu.suck(16) then break end
      Inv.refresh(slot)
      if Inv.name[slot] and cfg.fuelItems[Inv.name[slot]] then
        while Nav.fuel() < (c.fuelTarget or cfg.outpostMinerFuel) and turtle.getItemCount(slot) > 0 do
          if not turtle.refuel(1) then break end
          got = got + 1
        end
        Inv.refresh(slot)
      elseif Inv.name[slot] then
        fu.drop()   -- yakit olmayan esya: geri koy
        Inv.refresh(slot)
        break
      end
    end
    -- 3) yaninda tasinacak yakit (loader zinciri icin)
    local have = fuelItemCount()
    guard = 0
    while have < keep and guard < 8 do
      guard = guard + 1
      local slot = firstEmpty()
      if not slot then break end
      turtle.select(slot)
      if not fu.suck(math.min(64, keep - have)) then break end
      Inv.refresh(slot)
      if not (Inv.name[slot] and cfg.fuelItems[Inv.name[slot]]) then fu.drop(); Inv.refresh(slot); break end
      have = fuelItemCount()
    end
  end
  Inv.scan()
  Inv.compact()
  A.full = false
  turtle.select(1)
  return true, ("birakilan %d, yakilan %d, yakit %s"):format(deposited, got, tostring(Nav.fuel()))
end

-- Konvoy: tum yolu al, kontrolcunun izin verdigi indekse (A.limitN) kadar durmadan yuru.
-- Indeks 0 = c.start, 1..#path = yol hucreleri. Her adimda ilerleme bildirilir.
local function waitLimit(i, id)
  while not (A.limitFor == id and i <= (A.limitN or -1)) do
    Nav.check()
    if not Nav.yielding then Nav.pollYield() end
    local t = os.startTimer(0.5)
    while true do
      local e, a = os.pullEvent()
      if e == "hm_limit" or e == "hm_wake" or (e == "timer" and a == t) then break end
    end
  end
end

CMD.follow = function(c)
  if A.limitFor ~= c.id then A.limitFor, A.limitN = c.id, c.limit or -1 end
  local path = c.path or {}
  local function prog(i) send({ t = "prog", id = c.id, i = i, pos = Nav.pos }) end
  local at = -1
  if U.eq(Nav.pos, c.start) then at = 0
  else
    for k = #path, 1, -1 do if U.eq(path[k], Nav.pos) then at = k; break end end
  end
  if at < 0 then
    waitLimit(0, c.id)
    local ok, why = true, nil
    if c.pre and #c.pre > 0 then ok, why = Nav.followPath(c.pre) end
    if not U.eq(Nav.pos, c.start) then ok, why = Nav.goTo(c.start) end
    if not U.eq(Nav.pos, c.start) then return false, why or "baslangica varilamadi" end
    at = 0
  end
  prog(at)
  local last = math.min(#path, c.last or #path)
  for i = at + 1, last do
    waitLimit(i, c.id)
    local ok, why = Nav.stepTo(path[i])
    if not ok then return false, why end
    prog(i)
  end
  face(c.face)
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
      local fl = Nav.fuel()
      send({ t = "ack", id = c.id, ok = res.ok, why = res.why, pos = Nav.pos, dir = Nav.dir, fuel = (fl == math.huge) and 999999 or fl })
      pcall(upkeep)
    elseif A.yieldReq then
      -- bostayken yol istendi: cekil, gecmesini bekle, geri don
      local r = A.yieldReq
      A.yieldReq = nil
      if os.clock() - r.at < 12 then
        A.state = "yol veriyor"
        print("Yol veriliyor...")
        pcall(Nav.yield, r.avoid)
        A.state = "idle"
        send(status())
      end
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
        elseif msg.t == "limit" then
          -- konvoy izni (komut henuz baslamamis olsa da saklanir)
          if type(msg.id) == "number" and msg.id >= A.lastAccepted then
            A.limitFor, A.limitN = msg.id, msg.n
            os.queueEvent("hm_limit")
          end
        elseif msg.t == "yield" then
          A.yieldReq = { avoid = msg.avoid, at = os.clock() }
          os.queueEvent("hm_wake")
        elseif msg.t == "lists" then
          Blocks.import(msg.entries)
          Blocks.saveFile(LISTS_FILE, Blocks.export())
        elseif msg.t == "floors" then
          Nav.setFloors(msg.list)
        elseif msg.t == "ping" then
          send(status())
        elseif msg.t == "update" and type(msg.files) == "table" then
          -- uzaktan guncelleme: sadece /hivemind/ altindaki dosyalar, sonra yeniden baslat
          local n = 0
          for path, content in pairs(msg.files) do
            if type(path) == "string" and type(content) == "string"
              and path:sub(1, 10) == "/hivemind/" and not path:find("%.%.") then
              local f = fs.open(path, "w")
              if f then f.write(content); f.close(); n = n + 1 end
            end
          end
          send({ t = "updated", n = n })
          print("Guncellendi (" .. n .. " dosya), yeniden baslatiliyor...")
          os.sleep(0.5)
          os.reboot()
        end
      end
    end
  end
end

local function heartbeat()
  while true do
    if Blocks.learnedDirty then
      Blocks.learnedDirty = false
      Blocks.saveFile(LEARN_FILE, Blocks.learned)
    end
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
    print("Kazilan: " .. A.mined .. "  Focus: " .. A.ores .. "  Atilan: " .. A.dropped)
    print("Bos slot: " .. Inv.empties() .. (A.full and "  (DOLU)" or ""))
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
Nav.loadFloors()
local saved = Blocks.loadFile(LISTS_FILE)
if saved then Blocks.import(saved) end
Blocks.learned = Blocks.loadFile(LEARN_FILE) or {}
Inv.scan()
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
