-- Hivemind kontrolcu bilgisayari.
--
-- Kademeler:
--   turtle -> birim (solo: tek miner | grup: >=1 miner + >=1 loader formasyonu)
--          -> suru  (>=2 grup, ust uste katmanlar halinde birlikte ilerler)
--
-- * Turtle'lari kaydeder, birimlere atar, her birimin/surunun beynini calistirir
-- * Turtle'larin bildirdigi her blogu 3B haritaya yazar (/hivemap)
-- * Monitor varsa kontrol panelini, terminalde komut satirini calistirir
local U = require("lib.util")
local cfg = require("lib.config")
local net = require("lib.net")
local Map = require("lib.map")
local AStar = require("lib.astar")
local Sched = require("lib.sched")
local Unit = require("lib.unit")
local Swarm = require("lib.swarm")
local Blocks = require("lib.blocks")
local Panel = require("lib.panel")
local R3 = require("lib.render3d")
local Score = require("lib.score")
local Watch = require("lib.watch")
local ViewSrv = require("lib.viewsrv")
local Outpost = require("lib.outpost")

local Ctl = { members = {}, units = {}, swarms = {}, outposts = {}, nextCmd = 0, logs = {}, dirty = false,
  autoInternal = false }
Ctl.Unit, Ctl.Swarm, Ctl.Blocks, Ctl.Map, Ctl.Score, Ctl.Watch = Unit, Swarm, Blocks, Map, Score, Watch
local ACTIVE = { mining = true, deploying = true, recalling = true }

---------------------------------------------------------------- log
-- log.txt en fazla LOG_MAX bayt; dolunca log.old.txt olur (diski doldurmasin).
-- Disk dolu olsa bile log yazmak hicbir gorevi cokertmez.
local LOG_FILE, LOG_OLD, LOG_MAX = "/hivemind/log.txt", "/hivemind/log.old.txt", 48 * 1024

function Ctl.log(msg)
  local line = os.date("%H:%M:%S") .. " " .. msg
  Ctl.logs[#Ctl.logs + 1] = line
  if #Ctl.logs > 100 then table.remove(Ctl.logs, 1) end
  pcall(function()
    if Ctl.logSize == nil then Ctl.logSize = fs.exists(LOG_FILE) and fs.getSize(LOG_FILE) or 0 end
    if Ctl.logSize > LOG_MAX then
      if fs.exists(LOG_OLD) then fs.delete(LOG_OLD) end
      fs.move(LOG_FILE, LOG_OLD)
      Ctl.logSize = 0
    end
    local f = fs.open(LOG_FILE, "a")
    if f then
      Ctl.logSize = Ctl.logSize + #line + 1
      local ok = pcall(f.writeLine, line)
      f.close()
      if not ok then Ctl.diskErr = "log yazilamadi (disk dolu?)" end
    end
  end)
end

-- Disk dolmak uzereyse haritadan eski katlari sil: hicbir turtle'in/karakolun yakininda olmayan
-- katlarin tas/hava kayitlari gider; listedeki bloklar (cevherler) her zaman kalir.
Ctl.PRUNE_FREE, Ctl.PRUNE_KEEP_Y = 96 * 1024, 10

function Ctl.pruneMapIfFull()
  local free = Ctl.freeSpace()
  if not free or free >= Ctl.PRUNE_FREE then return end
  if Ctl.prunedAt and U.now() - Ctl.prunedAt < 600 then return end
  Ctl.prunedAt = U.now()
  local ys = {}
  for _, m in pairs(Ctl.members) do if m.pos then ys[#ys + 1] = m.pos.y end end
  for _, o in pairs(Ctl.outposts) do if o.pos then ys[#ys + 1] = o.pos.y end end
  for _, e in ipairs(Ctl.autoEntities()) do
    local I = Ctl.autoInfo(e)
    if I and I.y then ys[#ys + 1] = I.y end
  end
  local before = Map.known
  local n = Map.prune(function(y, name)
    if name and Blocks.find(name) then return true end
    for _, yy in ipairs(ys) do if math.abs(y - yy) <= Ctl.PRUNE_KEEP_Y then return true end end
    return false
  end)
  if n > 0 then
    Ctl.log(("Disk doluyordu (%d KB bos): haritadan uzak eski katlar silindi (%d / %d hucre). Cevherler korundu.")
      :format(math.floor(free / 1024), n, before))
  end
end

-- Kontrolcu diskinde bos yer (bayt) ya da nil
function Ctl.freeSpace()
  if not fs.getFreeSpace then return nil end
  local ok, n = pcall(fs.getFreeSpace, "/hivemind")
  return ok and n or nil
end

---------------------------------------------------------------- kalicilik
function Ctl.save()
  local data = { units = {}, swarms = {}, members = {}, blocks = Blocks.export(), mapBounds = Map.bounds, outposts = {} }
  for n, o in pairs(Ctl.outposts) do
    data.outposts[n] = { name = o.name, pos = o.pos, dir = o.dir, server = o.server, points = o.points, autoNext = o.autoNext, floor = o.floor }
  end
  for name, u in pairs(Ctl.units) do data.units[name] = u:serialize() end
  for name, sw in pairs(Ctl.swarms) do data.swarms[name] = sw:serialize() end
  for id, m in pairs(Ctl.members) do
    data.members[id] = { id = id, label = m.label, kind = m.kind, pos = m.pos, dir = m.dir, acc = m.acc,
      raw_mined = m.raw_mined, raw_ores = m.raw_ores }
  end
  -- Once gecici dosyaya yaz; basarili olursa eskisini yedekle ve yerine koy. Disk dolup yazma yarida
  -- kalirsa eski kayit bozulmaz.
  local text = textutils.serialize(data)
  local tmp, bak = cfg.stateFile .. ".tmp", cfg.stateFile .. ".bak"
  local ok, err = pcall(function()
    local f = fs.open(tmp, "w")
    if not f then error("acilamadi", 0) end
    local wok, werr = pcall(f.write, text)
    f.close()
    if not wok then error(werr, 0) end
    if fs.getSize and fs.getSize(tmp) < #text then error("eksik yazildi", 0) end
    if fs.exists(bak) then fs.delete(bak) end
    if fs.exists(cfg.stateFile) then fs.move(cfg.stateFile, bak) end
    fs.move(tmp, cfg.stateFile)
  end)
  if not ok then pcall(fs.delete, tmp) end
  Ctl.pruneMapIfFull()
  local mok, merr = Map.save()
  if not ok or not mok then
    local why = "kayit yazilamadi: " .. tostring(not ok and err or merr)
    if Ctl.diskErr ~= why then Ctl.diskErr = why; Ctl.log("UYARI: " .. why) end
  else
    Ctl.diskErr = nil
    Ctl.dirty = false
  end
end

local function readState(path)
  if not fs.exists(path) then return nil end
  local f = fs.open(path, "r")
  if not f then return nil end
  local text = f.readAll()
  f.close()
  local ok, data = pcall(textutils.unserialize, text or "")
  return ok and type(data) == "table" and data or nil
end

function Ctl.load()
  local data = readState(cfg.stateFile)
  if not data then
    -- kayit bozuk/eksik (ornegin disk doluyken yazildi): yedekten ac
    data = readState(cfg.stateFile .. ".bak")
    if data then print("Kayit dosyasi bozuk, yedekten acildi") end
  end
  if type(data) ~= "table" then return end
  if data.blocks then Blocks.import(data.blocks) end
  if data.mapBounds then Map.bounds = data.mapBounds end
  for n, o in pairs(data.outposts or {}) do
    Ctl.outposts[n] = { name = n, pos = o.pos, dir = o.dir or 0, server = o.server, points = o.points, autoNext = o.autoNext, floor = o.floor }
  end
  for id, m in pairs(data.members or {}) do
    Ctl.members[id] = { id = id, label = m.label, kind = m.kind, pos = m.pos, dir = m.dir, lastDone = 0, acc = m.acc,
      raw_mined = m.raw_mined, raw_ores = m.raw_ores }
  end
  for name, ud in pairs(data.units or {}) do
    local u = Unit.new(Ctl, name, ud.kind, ud)
    Ctl.units[name] = u
    for slot, id in pairs(u.slots) do
      local m = Ctl.members[id]
      if m then m.unit, m.slot = name, slot else u.slots[slot] = nil end
    end
  end
  for name, sd in pairs(data.swarms or {}) do
    Ctl.swarms[name] = Swarm.new(Ctl, name, sd)
  end
  -- eski surum: tek, genel otomatik kazi kaydi -> birimin kendi kaydi
  local A = data.auto
  if type(A) == "table" and A.on and Ctl.entity(A.target) then
    local e = Ctl.entity(A.target)
    local o = Ctl.outposts[e.outpost or ""]
    e.auto = { on = true, jobStarted = A.jobStarted, dir = (A.dir or 0) > 0 and A.dir or nil }
    if o and e.auto.dir then
      local step, height = Ctl.autoGeometry(e)
      local top = o.pos.y - 5 - (A.level or 0) * step
      e.auto.band = { top = top, step = step, height = height }
      o.autoNext = top - step
    end
  end
  for _, e in ipairs(Ctl.autoEntities()) do e.auto.failSince = nil end   -- zaman damgasi gecersiz
end

---------------------------------------------------------------- komut / yol
function Ctl.command(m, op, params)
  local id = math.max(Ctl.nextCmd + 1, os.epoch("utc"))
  Ctl.nextCmd = id
  local msg = params or {}
  msg.t, msg.id, msg.op = "cmd", id, op
  m.lastCmd = msg
  m.pending = id
  m.cmdAt, m.cmdOp = U.now(), op
  net.send(m.id, msg)
  return id
end

function Ctl.send(id, msg) net.send(id, msg) end

---------------------------------------------------------------- karakol zeminleri
-- Sunuculu karakollarin zemin bolgeleri (bkz. lib/outpost.lua). Turtle'lara da gonderilir;
-- turtle zemin bolgesindeki hicbir blogu kazmaz, oraya sadece delikten (dock sutunu) girer.
local floorCache, floorAt = nil, 0
function Ctl.floors()
  if floorCache and U.now() - floorAt < 2 then return floorCache end
  local list = {}
  local names = {}
  for n in pairs(Ctl.outposts) do names[#names + 1] = n end
  table.sort(names)
  for _, n in ipairs(names) do
    local o = Ctl.outposts[n]
    local cnt = 0
    for _, u in pairs(Ctl.units) do if u.outpost == n then cnt = cnt + 1 end end
    local f = Outpost.floorZone(o, cnt)
    if f then list[#list + 1] = f end
  end
  floorCache, floorAt = list, U.now()
  local ks = {}
  for i, f in ipairs(list) do ks[i] = f.x .. "," .. f.y .. "," .. f.z .. "," .. f.r end
  floorCache.key = table.concat(ks, ";")
  return list
end

function Ctl.floorOf(o)
  for _, f in ipairs(Ctl.floors()) do
    if o and o.pos and f.x == o.pos.x and f.z == o.pos.z and f.y == o.pos.y - 1 then return f end
  end
  return nil
end

function Ctl.isFloor(x, y, z)
  for _, f in ipairs(Ctl.floors()) do
    if Outpost.inFloor(f, x, y, z) then return true end
  end
  return false
end

-- Turtle'in bildigi zemin listesi eskiyse gonder
local function syncFloors(m)
  local fl = Ctl.floors()
  if m.floorsKey ~= fl.key and (m.ver or 1) >= 5 then
    local list = {}
    for i, f in ipairs(fl) do list[i] = f end
    net.send(m.id, { t = "floors", list = list })
    m.floorsKey = fl.key
  end
end

-- avoidId verilirse diger turtle'larin durdugu hucrelerden kacinilir (hedef haric)
function Ctl.path(from, to, max, avoidId)
  if not from or not to then return {}, false end
  local pass = function(x, y, z) return Map.passable(x, y, z) and not Ctl.isFloor(x, y, z) end
  if avoidId then
    local occ = {}
    for id, m in pairs(Ctl.members) do
      if id ~= avoidId and m.pos and U.online(m) then occ[U.key(m.pos)] = true end
    end
    occ[U.key(to)] = nil
    pass = function(x, y, z) return not occ[x .. "," .. y .. "," .. z] and Map.passable(x, y, z) and not Ctl.isFloor(x, y, z) end
  end
  return AStar.find(from, to, pass, max or cfg.astarMax)
end

---------------------------------------------------------------- mesajlar
-- Konum/yakit guncelle (yol ve harcanan yakit istatistigi, "kipirdamiyor" tespiti icin)
local function setPos(m, pos)
  if type(pos) ~= "table" then return end
  if not U.eq(m.pos, pos) then
    Score.onPos(m, m.pos, pos)
    m.movedAt = U.now()
  end
  m.pos = pos
end

local function setFuel(m, f)
  if type(f) ~= "number" then return end
  Score.onFuel(m, m.fuel, f)
  m.fuel = f
end

local function teamActive(m)
  local u = m.unit and Ctl.units[m.unit]
  return u ~= nil and ACTIVE[u.state] == true
end

function Ctl.handle(id, msg)
  if type(msg) ~= "table" then return end
  if msg.t == "station" then return Ctl.onStation(id, msg) end
  local m = Ctl.members[id]
  if msg.t == "hello" or msg.t == "hb" then
    if not m then
      m = { id = id, lastDone = 0 }
      Ctl.members[id] = m
      Ctl.log("Yeni turtle #" .. id .. " (" .. tostring(msg.kind) .. ")")
      Ctl.dirty = true
    end
    local now = U.now()
    local wasOff = m.lastSeen ~= nil and not U.online(m)
    Score.onStatus(m, msg, teamActive(m), m.lastSeen and (now - m.lastSeen))
    m.kind, m.label, m.dir = msg.kind, msg.label, msg.dir
    setPos(m, msg.pos)
    setFuel(m, msg.fuel)
    m.fuelItems, m.free, m.full = msg.fuelItems, msg.free, msg.full
    m.state, m.ores, m.mined = msg.state, msg.ores, msg.mined
    m.ver = msg.ver or 1
    m.lastSeen = now
    if msg.t == "hello" then
      m.floorsKey = nil
      if m.unit and wasOff then
        Ctl.log("#" .. id .. " (" .. tostring(m.unit) .. "/" .. tostring(m.slot) .. ") yeniden baglandi")
      end
      net.send(id, { t = "role", swarm = m.unit, slot = m.slot })
      net.send(id, { t = "lists", entries = Blocks.export() })
      if m.pending and m.lastCmd then net.send(id, m.lastCmd) end
    end
    syncFloors(m)
  elseif not m then
    net.send(id, { t = "hello_req" })
  elseif msg.t == "ack" then
    m.lastSeen = U.now()
    setPos(m, msg.pos)
    if msg.dir then m.dir = msg.dir end
    setFuel(m, msg.fuel)
    if msg.ok == false and msg.why ~= "aborted" then
      m.failStreak, m.failWhy, m.failAt = (m.failStreak or 0) + 1, msg.why, U.now()
    elseif msg.ok then
      m.failStreak = 0
    end
    local c = m.lastCmd
    if c and c.id == msg.id and msg.ok then
      if c.op == "feed" and tonumber(msg.why) then
        Score.add(m, "fed", tonumber(msg.why))
      elseif c.op == "service" then
        local n = tostring(msg.why):match("birakilan (%d+)")
        if n then Score.add(m, "dep", tonumber(n)) end
      end
    end
    if msg.id >= (m.lastDone or 0) then
      m.lastDone, m.lastOk, m.lastWhy = msg.id, msg.ok, msg.why
    end
    if m.pending == msg.id then m.pending = nil end
  elseif msg.t == "updated" then
    Ctl.log("#" .. id .. " guncellendi (" .. tostring(msg.n) .. " dosya), yeniden basliyor")
  elseif msg.t == "prog" then
    -- konvoy ilerlemesi: her adimda yol indeksi + konum
    m.lastSeen = U.now()
    setPos(m, msg.pos)
    m.progId, m.progI = msg.id, msg.i
  elseif msg.t == "blocked" and type(msg.target) == "table" then
    m.lastSeen = U.now()
    setPos(m, msg.pos)
    m.blocked = { target = msg.target, at = U.now() }
    Ctl.resolveBlock(m)
  elseif msg.t == "scan" and type(msg.b) == "table" then
    m.lastSeen = U.now()
    local u = m.unit and Ctl.units[m.unit]
    for _, b in ipairs(msg.b) do
      Map.set(b[1], b[2], b[3], b[4])
      if u and Blocks.isFocus(b[4]) then u:onOre({ x = b[1], y = b[2], z = b[3] }, b[4]) end
    end
  end
end

---------------------------------------------------------------- yol verme
-- Bir turtle baska bir turtle'a takildiginda: yuz yuze kilitlenmede biri (miner loader'a,
-- ayni turdeyse numarasi buyuk olan) yana cekilir; onunde bosta duran turtle ise kenara cekilir.
function Ctl.resolveBlock(a)
  local now = U.now()
  local b
  for _, m in pairs(Ctl.members) do
    if m ~= a and m.pos and U.eq(m.pos, a.blocked.target) and U.online(m) then b = m end
  end
  if not b then return end
  local headOn = b.blocked and now - b.blocked.at < 10 and U.eq(b.blocked.target, a.pos)
  local yielder, other
  if headOn then
    if a.kind ~= "loader" and b.kind == "loader" then yielder, other = a, b
    elseif b.kind ~= "loader" and a.kind == "loader" then yielder, other = b, a
    elseif a.id > b.id then yielder, other = a, b
    else yielder, other = b, a end
  else
    -- b de hareket halindeyse onun bildirimini bekle (yuz yuzeyse kural tek birini secer);
    -- b bosta duruyor ya da baska birine takili degilse kenara cekilsin
    if b.blocked and now - b.blocked.at < 10 then return end
    if b.state and b.state ~= "idle" then return end
    yielder, other = b, a
  end
  if yielder.yieldUntil and now < yielder.yieldUntil then return end
  yielder.yieldUntil = now + 20
  net.send(yielder.id, { t = "yield", avoid = other.pos })
  Ctl.log(("Yol verme: #%d (%s) -> #%d icin kenara cekiliyor%s"):format(yielder.id, tostring(yielder.slot or yielder.kind),
    other.id, headOn and " (yuz yuze)" or ""))
end

---------------------------------------------------------------- birim / suru yonetimi
local function nameFree(name)
  return name and not Ctl.units[name] and not Ctl.swarms[name]
end

local function autoName(prefix)
  local i = 1
  while not nameFree(prefix .. i) do i = i + 1 end
  return prefix .. i
end

Ctl.autoName = autoName
Ctl.nameFree = nameFree

function Ctl.entity(name)
  return Ctl.units[name or ""] or Ctl.swarms[name or ""]
end

function Ctl.isSwarm(e) return getmetatable(e) == Swarm end

function Ctl.newUnit(name, kind)
  kind = kind or "group"
  name = name or autoName(kind == "solo" and "solo" or "grup")
  if not nameFree(name) then return nil, "bu isim kullaniliyor: " .. name end
  local u = Unit.new(Ctl, name, kind)
  Ctl.units[name] = u
  Sched.spawn(function() u:run() end, "unit:" .. name)
  Ctl.log((kind == "solo" and "Solo" or "Grup") .. " olusturuldu: " .. name)
  Ctl.dirty = true
  return u
end

function Ctl.newSwarm(name, groupNames)
  name = name or autoName("suru")
  if not nameFree(name) then return nil, "bu isim kullaniliyor: " .. name end
  if #groupNames < Swarm.MIN_GROUPS then return nil, "suru icin en az " .. Swarm.MIN_GROUPS .. " grup gerekli" end
  for _, gn in ipairs(groupNames) do
    local g = Ctl.units[gn]
    if not g then return nil, "grup bulunamadi: " .. gn end
    if g.kind ~= "group" then return nil, gn .. " bir grup degil (solo suruye katilamaz)" end
    if g.parent then return nil, gn .. " zaten " .. g.parent .. " surusunde" end
  end
  local sw = Swarm.new(Ctl, name)
  for _, gn in ipairs(groupNames) do
    sw.groups[#sw.groups + 1] = gn
    Ctl.units[gn].parent = name
  end
  Ctl.swarms[name] = sw
  Sched.spawn(function() sw:run() end, "swarm:" .. name)
  Ctl.log("Suru olusturuldu: " .. name .. " (" .. table.concat(groupNames, ", ") .. ")")
  Ctl.dirty = true
  return sw
end

-- Suru calisiyor mu? (grup ekleme/cikarma icin durmus olmali)
local function swarmBusy(sw)
  if Ctl.autoOn(sw) then return "otomatik kazi acik (once DURDUR)" end
  local st = sw.state
  if st == "mining" or st == "deploying" or st == "recalling" then return sw.name .. " calisiyor (once DURDUR/PAUSE)" end
  for _, g in ipairs(sw:groupList()) do
    if g.state == "mining" or g.state == "deploying" or g.state == "recalling" then
      return g.name .. " hala calisiyor (" .. g.state .. ")"
    end
  end
  return nil
end

-- Katman sayisi degisti: rota ilerlemesi ve otomatik kazinin kat kaydi gecersiz (bant
-- yuksekligi katman sayisina bagli). Sonraki BASLAT katmanlari yeniden dizer.
local function swarmRelayout(sw, extra)
  sw.origin = nil
  local list = sw:groupList()
  if extra then list[#list + 1] = extra end
  for _, u in ipairs(list) do
    u.s, u.d, u.resumeS, u.origin, u.routeDone, u.chainNext, u.laneLen = 0, 0, nil, nil, nil, nil, nil
    u.ops, u.busy, u.queue, u.queued = {}, {}, {}, {}
    u.autoResume = false
    if u.auto then u.auto.band, u.auto.dir, u.auto.jobStarted = nil, nil, false end
  end
  if sw.auto then sw.auto.band, sw.auto.dir, sw.auto.jobStarted, sw.auto.nextFlip = nil, nil, false, nil end
  sw.laneLen = nil
  if sw.state ~= "parked" then sw:setState("idle", "Katmanlar degisti, BASLAT ile yeniden dizilir") end
end

-- Mevcut suruye grup ekle (en uste yeni katman olarak; pos verilirse o siraya, 1 = en alt)
function Ctl.swarmAddGroup(sw, gn, pos)
  if not Ctl.isSwarm(sw) then return false, "suru degil: " .. tostring(sw and sw.name) end
  local why = swarmBusy(sw)
  if why then return false, why end
  local g = Ctl.units[gn or ""]
  if not g then return false, "grup bulunamadi: " .. tostring(gn) end
  if g.kind ~= "group" then return false, gn .. " bir grup degil (solo suruye katilamaz)" end
  if g.parent then return false, gn .. " zaten " .. g.parent .. " surusunde" end
  if Ctl.autoOn(g) then return false, gn .. " otomatik kazida (once DURDUR)" end
  local st = g.state
  if st == "mining" or st == "deploying" or st == "recalling" then return false, gn .. " calisiyor (once durdurun)" end
  pos = math.max(1, math.min(tonumber(pos) or (#sw.groups + 1), #sw.groups + 1))
  table.insert(sw.groups, pos, gn)
  g.parent = sw.name
  g.outpost = sw.outpost
  swarmRelayout(sw)
  Ctl.log("Suruye grup eklendi: " .. sw.name .. " + " .. gn .. " (katman " .. pos .. ", ilerleme sifirlandi)")
  Ctl.dirty = true
  return true
end

-- Suruden grup cikar (grup bagimsiz olur, turtle'lari grupta kalir)
function Ctl.swarmRemoveGroup(sw, gn)
  if not Ctl.isSwarm(sw) then return false, "suru degil: " .. tostring(sw and sw.name) end
  local idx
  for i, n in ipairs(sw.groups) do if n == gn then idx = i end end
  if not idx then return false, tostring(gn) .. " " .. sw.name .. " surusunde degil" end
  local why = swarmBusy(sw)
  if why then return false, why end
  if #sw.groups - 1 < Swarm.MIN_GROUPS then
    return false, "suruda en az " .. Swarm.MIN_GROUPS .. " grup kalmali (suruyu silebilirsiniz)"
  end
  table.remove(sw.groups, idx)
  local g = Ctl.units[gn]
  if g then g.parent = nil end
  swarmRelayout(sw, g)
  Ctl.log("Suruden grup cikarildi: " .. sw.name .. " - " .. gn .. " (ilerleme sifirlandi)")
  Ctl.dirty = true
  return true
end

function Ctl.unassign(m)
  local u = m.unit and Ctl.units[m.unit]
  if u and u.slots[m.slot] == m.id then u.slots[m.slot] = nil end
  m.unit, m.slot = nil, nil
  net.send(m.id, { t = "role" })
  Ctl.dirty = true
end

function Ctl.delete(e)
  if Ctl.autoOn(e) then return false, "otomatik kazi acik (once DURDUR)" end
  if Ctl.isSwarm(e) then
    for _, g in ipairs(e:groupList()) do g.parent = nil end
    e.deleted = true
    Ctl.swarms[e.name] = nil
  else
    if e.parent then return false, "once " .. e.parent .. " surusunu silin" end
    for _, id in pairs(e.slots) do
      local m = Ctl.members[id]
      if m then Ctl.unassign(m) end
    end
    e.deleted = true
    e.state = "deleted"
    Ctl.units[e.name] = nil
  end
  Ctl.dirty = true
  return true
end

function Ctl.assign(u, slot, m)
  local valid = false
  for _, s in ipairs(u:slotList()) do if s == slot then valid = true end end
  if not valid then return false, "gecersiz slot: " .. tostring(slot) end
  local wantLoader = Unit.IS_LOADER[slot] == true
  if (m.kind == "loader") ~= wantLoader then
    return false, slot .. " slotu icin " .. (wantLoader and "loader" or "miner") .. " gerekli"
  end
  local old = u.slots[slot] and Ctl.members[u.slots[slot]]
  if old then Ctl.unassign(old) end
  Ctl.unassign(m)
  u.slots[slot] = m.id
  m.unit, m.slot = u.name, slot
  net.send(m.id, { t = "role", swarm = u.name, slot = slot })
  Ctl.dirty = true
  return true
end

function Ctl.freeTurtles(ref)
  local free = { miner = {}, loader = {} }
  for _, m in pairs(Ctl.members) do
    if not m.unit and U.online(m) then
      local k = (m.kind == "loader") and "loader" or "miner"
      free[k][#free[k] + 1] = m
    end
  end
  local function byDist(a, b)
    if ref and a.pos and b.pos then return U.manhattan(a.pos, ref) < U.manhattan(b.pos, ref) end
    return a.id < b.id
  end
  table.sort(free.miner, byDist)
  table.sort(free.loader, byDist)
  return free
end

-- Bos slotlari bosta olan cevrimici turtle'larla doldur (limit: en fazla miner/loader)
function Ctl.fill(u, maxMiners, maxLoaders)
  if Ctl.isSwarm(u) then
    local n = 0
    for _, g in ipairs(u:groupList()) do n = n + Ctl.fill(g) end
    return n
  end
  local ref = u.origin or (u:member("leader") and u:member("leader").pos)
  local free = Ctl.freeTurtles(ref)
  local n, nm, nl = 0, 0, 0
  for _, slot in ipairs(u.kind == "solo" and { "leader" } or Unit.MINERS) do
    if not u.slots[slot] and #free.miner > 0 and nm < (maxMiners or 99) then
      Ctl.assign(u, slot, table.remove(free.miner, 1)); n = n + 1; nm = nm + 1
    end
  end
  if u.kind ~= "solo" then
    for _, slot in ipairs(Unit.LOADERS) do
      if not u.slots[slot] and #free.loader > 0 and nl < (maxLoaders or 99) then
        Ctl.assign(u, slot, table.remove(free.loader, 1)); n = n + 1; nl = nl + 1
      end
    end
  end
  Ctl.log("[" .. u.name .. "] " .. n .. " turtle atandi")
  return n
end

-- Bosta olan turtle'lari n gruba esit bolup bir suru kur
function Ctl.autoSwarm(name, n)
  n = n or 2
  if n < Swarm.MIN_GROUPS then return nil, "en az " .. Swarm.MIN_GROUPS .. " grup" end
  local free = Ctl.freeTurtles()
  if #free.miner < n or #free.loader < n then
    return nil, ("%d grup icin en az %d miner ve %d loader lazim (bosta: %d miner, %d loader)")
      :format(n, n, n, #free.miner, #free.loader)
  end
  name = name or autoName("suru")
  if not nameFree(name) then return nil, "bu isim kullaniliyor: " .. name end
  local perM, extraM = math.floor(#free.miner / n), #free.miner % n
  local perL, extraL = math.floor(#free.loader / n), #free.loader % n
  local names = {}
  for i = 1, n do
    local g, err = Ctl.newUnit(autoName(name .. "-g"), "group")
    if not g then return nil, err end
    names[#names + 1] = g.name
    Ctl.fill(g, math.min(7, perM + (i <= extraM and 1 or 0)), math.min(3, perL + (i <= extraL and 1 or 0)))
  end
  return Ctl.newSwarm(name, names)
end

-- Birim (solo/grup) eylemleri. why: geri cagirma sebebi (sefer raporunda gorunur)
function Ctl.unitAction(u, act, why)
  local st = u.state
  if act == "deploy" or act == "start" then
    local ok, err = u:validate()
    if not ok then return false, err end
  end
  if act == "deploy" then
    if st == "mining" or st == "recalling" then return false, "once durdurun" end
    u:setState("deploying", "Deploy basliyor")
  elseif act == "start" then
    if st == "idle" then
      u.autoStart = true
      u:setState("deploying", "Deploy + kazi basliyor")
    elseif st == "parked" and u.parent then
      u.autoStart = true
      u:setState("deploying", "Yeniden yerlesip kaziya basliyor")
    elseif st == "ready" or st == "paused" or st == "parked" or st == "error" then
      if u.origin and u:inFormation() then
        u:setState("mining", "Kazi basladi")
      else
        -- uyeler formasyonda degil (ornegin konvoy yarida durduruldu): once yerles
        if (u.s or 0) > 0 then u.resumeS = u.s end
        u.autoStart = true
        u:setState("deploying", "Formasyon bozuk, once yerlesiliyor (s=" .. tostring(u.s) .. ")")
      end
    elseif st == "deploying" then
      u.autoStart = true
    end
  elseif act == "pause" then
    u:setState("paused", "Duraklatildi")
  elseif act == "recall" then
    if not u.origin then return false, "birim hic yerlesmedi" end
    u.autoResume = false
    u.returnWhy = why or "Geri cagrildi"
    u:setState("recalling", "Geri cagriliyor")
  elseif act == "stop" then
    for _, id in pairs(u.slots) do
      local m = Ctl.members[id]
      if m then Ctl.command(m, "stop") end
    end
    u.ops, u.busy = {}, {}
    u:setState("paused", "Acil durdurma")
  else
    return false, "bilinmeyen eylem"
  end
  return true
end

-- Otomatik kazi acik olan ekip elle yonetilemez (otomatik motorun kendi cagrilari haric)
function Ctl.locked(e)
  return Ctl.autoOn(e) and not Ctl.autoInternal
end
local LOCK_MSG = "otomatik kazi acik (once DURDUR)"

function Ctl.action(e, act, why)
  if Ctl.locked(e) then return false, LOCK_MSG end
  -- elle rota baslatildiysa otomatik kazinin yarim kalan rotasi artik gecersiz
  if not Ctl.autoInternal and (act == "deploy" or act == "start") then
    if e.auto then e.auto.jobStarted = false end
    e.laneLen = nil
    for _, u in ipairs(Ctl.isSwarm(e) and e:groupList() or { e }) do u.chainNext, u.laneLen = nil, nil end
  end
  if Ctl.isSwarm(e) then return e:action(act, why) end
  return Ctl.unitAction(e, act, why)
end

---------------------------------------------------------------- ayarlar (panel + terminal ortak)
-- Ayar kilitli mi? Donus: nil | "suruden" | "otomatik"
function Ctl.lockedKey(e, key)
  if not Ctl.isSwarm(e) and e.parent ~= nil and (key == "origin" or key == "heading" or key == "length") then return "suruden" end
  -- (length otomatikte karakoldan max uzakliktir; degisirse siradaki kat bandindan gecerli olur)
  if Ctl.autoOn(e) and (key == "origin" or key == "heading") then return "otomatik" end
  return nil
end

local function lockMsg(e, key)
  local why = Ctl.lockedKey(e, key)
  if why == "suruden" then return e.name .. " surude; ayari suruye yapin" end
  return "otomatik kazi bu ayari kendisi yonetir (once DURDUR)"
end

function Ctl.setOrigin(e, pos)
  if Ctl.lockedKey(e, "origin") then return false, lockMsg(e, "origin") end
  e.origin = pos and { x = pos.x, y = pos.y, z = pos.z } or nil
  Ctl.dirty = true
  return true
end

-- Baslangici lider turtle'in su anki konumu yap
function Ctl.originFromLeader(e)
  local u = Ctl.isSwarm(e) and e:groupList()[1] or e
  local L = u and u:member("leader")
  if not L or not L.pos then return false, "lider konumu bilinmiyor" end
  local ok, err = Ctl.setOrigin(e, L.pos)
  if ok and e.heading == nil then e.heading = L.dir end
  return ok, err
end

-- Rotayi sifirla: ilerleme (s) ve baslangic silinir; sonraki deploy liderin
-- o anki konumundan (ornegin karakoldan) bastan baslar. Yon korunur.
function Ctl.resetRoute(e)
  if Ctl.locked(e) then return false, LOCK_MSG end
  if not Ctl.isSwarm(e) and e.parent then return false, e.name .. " surude; suruyu sifirlayin" end
  local st = e.state
  if st == "mining" or st == "deploying" or st == "recalling" then return false, "once durdurun (PAUSE/STOP)" end
  local list = Ctl.isSwarm(e) and e:groupList() or { e }
  if Ctl.isSwarm(e) then e.origin = nil end
  for _, u in ipairs(list) do
    u.s, u.d, u.resumeS, u.origin, u.routeDone, u.chainNext = 0, 0, nil, nil, nil, nil
    u.ops, u.busy, u.queue, u.queued = {}, {}, {}, {}
  end
  if not Ctl.autoInternal then
    if e.auto then e.auto.jobStarted = false end
    e.laneLen = nil
    for _, u in ipairs(list) do u.laneLen = nil end
    Ctl.log("Rota sifirlandi: " .. e.name .. " (sonraki deploy liderin konumundan baslar)")
  end
  Ctl.dirty = true
  return true
end

---------------------------------------------------------------- otomatik kazi
-- Asil kazi yontemi. Her ekip (solo / grup / suru) kendi otomatik kazisini calistirir:
-- karakolun altinda bir kat bandi ayirir ve o katta, karakolu ortalayan KAREYI (kenari
-- 2 x length: length = karakoldan en fazla uzaklik) yilan gibi (serpantin) seritlerle tamamen
-- kazar. Serit araligi ekibin gordugu genislik kadardir (solo 3; grup/suru kanat genisligine
-- gore, spread=1 tam grupta 9), boylece karenin o yuksekliginde gorulmeyen blok kalmaz.
-- Kat bitince ekip karakola DONMEZ: bir alt kata iner ve kareyi ters yonde tarar; bant bitince
-- siradaki bos banda iner ve bitirdigi koseden devam eder. Karakola sadece envanter/yakit
-- (hizmetten sonra ayni seritte kaldigi yerden devam), DURDUR ya da en alt kat icin donulur.
-- Ayni karakola bagli ekipler farkli bantlar alir, birbirinin katina girmez. Bant yuksekligi:
-- solo/grup 3 blok, suru (katman x katman araligi). Ilk bant karakolun 5 blok altindan baslar;
-- bedrock'a yaklasinca kazi kendiliginden biter.
-- DURDUR ile durdurulan ekip tekrar BASLAT'ta yarim kalan seridine kaldigi yerden devam eder.

-- Bir birimin rota boyunca gordugu yanal aralik [a, b] (lider kolonu 0, saga +) ve
-- formasyonun liderin ne kadar gerisinden geldigi (back). Kanat genisligi buradan gelir:
-- spread, dolu kanat slotlari ve yan taramalar hesaba katilir.
local function unitSpan(u)
  if u.kind == "solo" then return -1, 1, 0 end
  local seen, back, any = {}, 0, false
  local sp = u.cfg.spread or 1
  for _, slot in ipairs(Unit.MINERS) do
    if u.slots[slot] then
      local f, r = u:offset(slot)
      seen[r], any = true, true
      local side = u:sideScan(slot)
      if side == "both" or side == "left" then seen[r - 1] = true end
      if side == "both" or side == "right" then seen[r + 1] = true end
      back = math.max(back, -f)
    end
  end
  if not any then return -1, 1, 0 end
  local a, b
  if sp <= 3 then
    -- kesintisiz gorulen bant (eksik kanat varsa o taraf dar kalir)
    if not seen[0] then return 0, 0, back end
    a, b = 0, 0
    while seen[a - 1] do a = a - 1 end
    while seen[b + 1] do b = b + 1 end
  else
    -- genis aralikta kollar arasi zaten taranmaz: en distaki kollara kadar
    for r in pairs(seen) do
      a, b = math.min(a or r, r), math.max(b or r, r)
    end
  end
  return a, b, back
end

-- Ekibin serit genisligi: suruda butun katmanlarin ortak gordugu aralik
function Ctl.laneSpan(e)
  local list = Ctl.isSwarm(e) and e:groupList() or { e }
  local a, b, back
  for _, u in ipairs(list) do
    local ua, ub, ubk = unitSpan(u)
    a, b = math.max(a or ua, ua), math.min(b or ub, ub)
    back = math.max(back or 0, ubk)
  end
  if not a or a > b then a, b = 0, 0 end
  return a, b, back or 0
end

-- Kare: karakolu ortalar, her yone length (karakoldan en fazla uzaklik) blok.
-- Seritler dogu-bati yonunde, z boyunca ilerler.
local function autoSquare(e, o)
  local R = math.max(2, math.floor(e.cfg.length or 256))
  local x1, z1 = o.pos.x - R, o.pos.z - R
  return { x1 = x1, z1 = z1, x2 = o.pos.x + R, z2 = o.pos.z + R, S = 2 * R + 1 }
end

local function laneCount(band)
  return math.ceil(band.S / (band.b - band.a + 1))
end

-- leg (1 = ust kat, 2 = alt kat) ve serit k icin rota: baslangic (x, z), yon, uzunluk.
-- Ust katta seritler z1'den z2'ye, alt katta geri (z2'den z1'e) ilerler; her serit bir
-- oncekinin bittigi uctan ters yone gider (yilan). Alt katin ilk seridi ust katin bittigi
-- uctan baslar, ekip bos yol yurumez.
local function laneOf(band, leg, k)
  local W = band.b - band.a + 1
  local n = laneCount(band)
  if k < 1 or k > n then return nil end
  local east = (k % 2 == 1)
  if leg == 2 and n % 2 == 1 then east = not east end   -- ust kat batida (x2'de) bitti
  if band.flipX then east = not east end                -- onceki bant x2 tarafinda bitti
  local h = east and 1 or 3
  local c
  if leg == 1 then
    local w = band.z1 + (k - 1) * W      -- kapsanmamis ilk z (yukari dogru)
    c = east and (w - band.a) or (w + band.b)
  else
    local w = band.z2 - (k - 1) * W      -- kapsanmamis ilk z (asagi dogru)
    c = east and (w - band.b) or (w + band.a)
  end
  local len = band.S - 1 + (band.back or 0)
  return { x = east and band.x1 or band.x2, z = c, heading = h, length = len }
end
Ctl.autoLaneOf = laneOf

-- step: bant basina inis, height: en ust katmanin en alt katmana uzakligi
function Ctl.autoGeometry(e)
  if Ctl.isSwarm(e) then
    local n, gap = #e:groupList(), e.cfg.layerGap or 3
    return n * gap, (n - 1) * gap
  end
  return 3, 0
end

-- Ekip otomatik kazida mi? (suru icindeki grup icin surunun durumu)
function Ctl.autoOn(e)
  if not e then return false end
  if e.auto and e.auto.on then return true end
  if not Ctl.isSwarm(e) and e.parent then
    local sw = Ctl.swarms[e.parent]
    return sw ~= nil and sw.auto ~= nil and sw.auto.on == true
  end
  return false
end

function Ctl.autoEntities()
  local r = {}
  for _, sw in pairs(Ctl.swarms) do if sw.auto and sw.auto.on then r[#r + 1] = sw end end
  for _, u in pairs(Ctl.units) do if not u.parent and u.auto and u.auto.on then r[#r + 1] = u end end
  table.sort(r, function(a, b) return a.name < b.name end)
  return r
end

-- Yarim kalmis (karakola erken donulmus) bir rota var mi? (suruda bir grup rotayi bitirdiyse bitti)
function Ctl.routeUnfinished(e)
  local list = Ctl.isSwarm(e) and e:groupList() or { e }
  for _, u in ipairs(list) do
    if u.routeDone or (u.resumeS and u.resumeS >= u:routeLen()) then return false end
  end
  return true
end

local function internal(fn, ...)
  Ctl.autoInternal = true
  local ok, a, b = pcall(fn, ...)
  Ctl.autoInternal = false
  if not ok then return false, a end
  return a, b
end

-- Karakolun altinda siradaki bos bandi ayir
-- Cift bant: ust katta (top) kare kazilir, sonra bir alt katta (top - step) kare ters yonde
-- kazilir. Iki kat birlikte ayrilir, baska ekip giremez.
-- Bant, ayrildigi andaki kareyi ve serit genisligini (kanat genisligi) saklar; ekip
-- sonradan degisse de yarim kalan kat ayni seritlerle bitirilir.
-- flipX: ilk serit batiya (x2'den) baslar (onceki bant x2 tarafinda bittiyse)
local function claimBand(e, o, flipX)
  local step, height = Ctl.autoGeometry(e)
  local top = o.autoNext or (o.pos.y - 5)
  local band
  if top - step - height - 1 <= cfg.minY + 2 then
    -- tek kat sigiyorsa sadece ust kat
    if top - height - 1 <= cfg.minY + 2 then return nil end
    o.autoNext = top - step
    band = { top = top, step = step, height = height }
  else
    o.autoNext = top - 2 * step
    band = { top = top, step = step, height = height, paired = true }
  end
  Ctl.dirty = true
  local sq = autoSquare(e, o)
  for k, v in pairs(sq) do band[k] = v end
  band.a, band.b, band.back = Ctl.laneSpan(e)
  band.flipX = flipX or nil
  return band
end

-- Bandin son seridi hangi x tarafinda bitiyor? (true: x2 / dogu tarafi)
local function bandEndsEast(band)
  local L = laneOf(band, band.paired and 2 or 1, laneCount(band))
  return L.heading == 1
end

-- Rota sonuna gelip bekleyen (gidis bitti, donus rotasi bekleniyor) ekip
function Ctl.atRouteEnd(e)
  local list = Ctl.isSwarm(e) and e:groupList() or { e }
  if #list == 0 then return false end
  for _, u in ipairs(list) do
    if not (u.routeDone and u.state == "ready") then return false end
  end
  return true
end

local function setChain(e, v)
  for _, u in ipairs(Ctl.isSwarm(e) and e:groupList() or { e }) do u.chainNext = v or nil end
end

-- Ekip hazir mi? Hazir degilse ne eksik (kullaniciya gosterilecek)
function Ctl.autoReady(e)
  if not e then return false, "ekip yok" end
  if not Ctl.isSwarm(e) and e.parent then return false, e.name .. " bir surude; suruyu secin" end
  local ok, err = e:validate()
  if not ok then return false, err, "team" end
  if not (e.outpost and Ctl.outposts[e.outpost]) then return false, "bir karakola bagli degil", "outpost" end
  return true
end

function Ctl.autoStart(name)
  local e = type(name) == "table" and name or Ctl.entity(name)
  if not e then return false, "bulunamadi: " .. tostring(name) end
  local ok, err = Ctl.autoReady(e)
  if not ok then return false, err end
  local st = e.state
  if (st == "mining" or st == "deploying") and not (e.auto and e.auto.jobStarted) then
    return false, "ekip su an elle calisiyor; once DURDUR"
  end
  local A = e.auto or {}
  e.auto = A
  A.on, A.retries, A.failSince, A.since = true, 0, nil, U.now()
  Ctl.log("Otomatik kazi acildi: " .. e.name .. (A.band and (" (y=" .. A.band.top .. " bandindan devam)") or ""))
  -- duraklamis ekip yarim rotasina hemen devam etsin
  if A.jobStarted and (st == "paused" or st == "error" or st == "ready") then internal(Ctl.action, e, "start") end
  Ctl.dirty = true
  return true
end

function Ctl.autoStop(e, why)
  if type(e) ~= "table" then e = Ctl.entity(e) end
  if not (e and e.auto and e.auto.on) then return end
  e.auto.on = false
  e.auto.failSince = nil
  Ctl.log("Otomatik kazi kapandi: " .. e.name .. (why and (" (" .. why .. ")") or ""))
  Ctl.dirty = true
end

-- DURDUR: otomatik kaziyi kapat, ekip karakola (yoksa rota basina) donup park etsin.
-- Donunce sefer raporu (skor tablosu) gosterilir.
function Ctl.stopTeam(e)
  if not e then return false, "ekip yok" end
  if not Ctl.isSwarm(e) and e.parent then return false, e.name .. " bir surude; suruyu durdurun" end
  Ctl.autoStop(e, "DURDUR")
  local st = e.state
  if st == "idle" or st == "parked" then return true, "ekip zaten bekliyor" end
  if st == "recalling" then
    -- yakit/envanter icin donuyorsa hizmetten sonra devam etmesin
    e.autoResume = false
    if Ctl.isSwarm(e) then for _, g in ipairs(e:groupList()) do g.autoResume = false end end
    e.returnWhy = "Durduruldu"
    return true, "ekip zaten donuyor; varinca park edecek"
  end
  local ok, err = Ctl.action(e, "recall", "Durduruldu")
  if not ok then
    Ctl.action(e, "stop")
    return false, "geri donemedi (" .. tostring(err) .. "); turtle'lar oldugu yerde durduruldu"
  end
  return true
end

-- Mevcut seridi (bant + kat + serit) bastan baslat
local function autoStartJob(e)
  local A = e.auto
  local o = Ctl.outposts[e.outpost or ""]
  if not o then return Ctl.autoStop(e, "karakol bulunamadi") end
  if A.band and not A.band.S then
    -- eski (+ seklindeki) kayittan gelen bant: ayni katta kare olarak devam et
    local sq = autoSquare(e, o)
    for k, v in pairs(sq) do A.band[k] = v end
    A.band.a, A.band.b, A.band.back = Ctl.laneSpan(e)
    A.lane, A.leg = nil, 1
  end
  if not A.band then
    A.band, A.leg, A.lane = claimBand(e, o, A.nextFlip), 1, 1
    A.nextFlip = nil
    if not A.band then
      Ctl.autoStop(e, "en alt kata ulasildi, kazi bitti")
      return internal(Ctl.stopTeam, e)
    end
  end
  A.dir = nil   -- eski (+ desen) alan
  if not A.band.paired then A.leg = 1 end
  A.leg = A.leg or 1
  A.lane = A.lane or 1
  local n = laneCount(A.band)
  local top = A.band.top - (A.leg == 2 and A.band.step or 0)
  local L = laneOf(A.band, A.leg, A.lane)
  -- suruda katmanlar en alttaki grubun y'sinden yukari dizilir
  local origin = { x = L.x, y = top - A.band.height, z = L.z }
  local ok, err = internal(Ctl.resetRoute, e)
  if ok then
    e.origin = origin
    e.heading = L.heading
    e.laneLen = L.length            -- cfg.length (karakoldan max uzaklik) degismez
    if Ctl.isSwarm(e) then ok, err = e:layout() end
    -- serit bitince karakola donme: siradaki serit / alt kat / alttaki bant oradan baslar
    -- (alt bant kalmadiysa autoNextJob ekibi karakola dondurur)
    setChain(e, true)
  end
  if ok then ok, err = internal(Ctl.action, e, "start") end
  A.jobStarted = ok and true or false
  A.y = top
  Ctl.log(("Oto %s: y=%d %s kat, serit %d/%d (%s)%s"):format(e.name, top, A.leg == 1 and "ust" or "alt", A.lane, n,
    U.dirName(L.heading), ok and "" or (" BASLAMADI: " .. tostring(err))))
  Ctl.dirty = true
  return ok
end

-- Siradaki serite gec (kat bitince alt kata, bant bitince alttaki bos banda) ve baslat
local function autoNextJob(e)
  local A = e.auto
  if A.jobStarted then A.routes = (A.routes or 0) + 1 end
  if A.band and A.band.S then
    A.lane = (A.lane or 0) + 1
    if A.lane > laneCount(A.band) then
      if A.band.paired and (A.leg or 1) == 1 then
        A.leg, A.lane = 2, 1          -- alt kat, kare ters yonde
      else
        -- bant bitti: karakola donmeden alttaki banda, bitirilen koseden devam
        A.nextFlip = bandEndsEast(A.band)
        A.band, A.leg, A.lane = nil, nil, nil
      end
    end
  elseif not A.band then
    A.leg, A.lane = nil, nil
  end
  -- (eski + desenli bant: autoStartJob ayni bandi kare olarak bastan kazar)
  A.retries, A.failSince, A.jobStarted = 0, nil, false
  return autoStartJob(e)
end

local function teamOffline(e)
  for _, u in ipairs(Ctl.isSwarm(e) and e:groupList() or { e }) do
    local on, tot = u:onlineCount()
    if on < tot then return true end
  end
  return false
end

local function autoTickOne(e)
  local A = e.auto
  if not A.jobStarted then
    -- ekip hala bir onceki isinden donuyorsa bekle; baslatilamadiysa 30 sn'de bir tekrar dene
    local st = e.state
    if st == "mining" or st == "deploying" or st == "recalling" then return end
    if A.failSince and U.now() - A.failSince < 30 then return end
    if autoStartJob(e) then
      A.failSince = nil
    elseif A.on then
      A.failSince, A.retries = U.now(), (A.retries or 0) + 1
    end
    return
  end
  local st = e.state
  -- serit bitti, ekip serit sonunda bekliyor: karakola donmeden siradaki seridi (ya da alt kati) baslat
  if Ctl.atRouteEnd(e) then
    if Ctl.isSwarm(e) then e:setState("ready", "Serit bitti, siradaki seride geciliyor") end
    return autoNextJob(e)
  end
  if st == "parked" then
    if not Ctl.routeUnfinished(e) then return autoNextJob(e) end
    -- karakola erken donulmus (DURDUR ya da hizmet): kaldigi yerden devam
    if not A.failSince then
      local ok, err = internal(Ctl.action, e, "start")
      Ctl.log("Oto " .. e.name .. ": yarim rotaya devam" .. (ok and "" or (" edilemedi: " .. tostring(err))))
      if ok then return end
    end
  elseif st == "mining" or st == "deploying" or st == "recalling" or st == "ready" then
    A.failSince = nil
    if st == "mining" then A.retries = 0 end
    if st == "ready" then internal(Ctl.action, e, "start") end
    return
  end
  -- paused / error / idle / devam edilemedi: biraz bekle, tekrar dene; olmazsa bu rotayi atla
  A.failSince = A.failSince or U.now()
  if U.now() - A.failSince > 30 then
    A.failSince = nil
    -- cevrimdisi turtle varken rotalari atlamak bosuna kat harcar: sadece bekle ve dene (uyari zaten var)
    if teamOffline(e) then
      if not A.waitLogged then Ctl.log("Oto " .. e.name .. ": cevrimdisi turtle var, donmesi bekleniyor") end
      A.waitLogged = true
      internal(Ctl.action, e, "start")
      return
    end
    A.waitLogged = nil
    A.retries = (A.retries or 0) + 1
    if A.retries > 3 then
      Ctl.log("Oto " .. e.name .. ": rota 3 kez basarisiz (" .. tostring(e.msg) .. "), sonrakine geciliyor")
      A.skipped = (A.skipped or 0) + 1
      A.jobStarted = false
      return autoNextJob(e)
    end
    Ctl.log("Oto " .. e.name .. ": yeniden deneniyor (" .. A.retries .. "/3)")
    local ok, err = internal(Ctl.action, e, "start")
    if not ok then Ctl.log("Oto " .. e.name .. ": " .. tostring(err)) end
  end
end

function Ctl.autoTick()
  for _, e in ipairs(Ctl.autoEntities()) do
    local ok, err = pcall(autoTickOne, e)
    Ctl.autoInternal = false
    if not ok then Ctl.log("Oto hata (" .. e.name .. "): " .. tostring(err)) end
  end
end

-- Otomatik kazinin durumu (panel/terminal icin)
function Ctl.autoInfo(e)
  local A = e and e.auto
  if not A then return nil end
  local B = A.band
  local y = B and B.top
  if y and B.paired and A.leg == 2 then y = y - B.step end
  local lanes = B and B.S and laneCount(B) or nil
  local L = lanes and A.lane and laneOf(B, A.leg or 1, A.lane)
  return { on = A.on, y = y, dirName = L and U.dirName(L.heading), heading = L and L.heading,
    lane = A.lane, lanes = lanes, size = B and B.S, width = B and B.a and (B.b - B.a + 1),
    dirIdx = A.lane, leg = B and B.paired and (A.leg or 1) or nil,
    routes = A.routes or 0, retries = A.retries or 0, skipped = A.skipped or 0 }
end

---------------------------------------------------------------- sefer / skor
function Ctl.tripBegin(e) Score.tripBegin(Ctl, e) end
function Ctl.tripEnd(e, why) return Score.tripEnd(Ctl, e, why) end

function Ctl.setHeading(e, d)
  if Ctl.lockedKey(e, "heading") then return false, lockMsg(e, "heading") end
  d = U.parseDir(d)
  if not d then return false, "yon: north/east/south/west" end
  e.heading = d
  Ctl.dirty = true
  return true
end

function Ctl.setCfg(e, key, v)
  if Ctl.lockedKey(e, key) then return false, lockMsg(e, key) end
  if e.cfg[key] == nil then return false, "bilinmeyen anahtar: " .. tostring(key) end
  v = tonumber(v)
  if not v then return false, "sayi bekleniyor" end
  e.cfg[key] = v
  -- suru ayari: ayni anahtari tasiyan gruplara da hemen uygula
  if Ctl.isSwarm(e) then
    for _, g in ipairs(e:groupList()) do if g.cfg[key] ~= nil then g.cfg[key] = v end end
  end
  Ctl.dirty = true
  return true
end

---------------------------------------------------------------- karakollar
function Ctl.outpostSet(name, pos, dir)
  name = name and tostring(name)
  if not name or name == "" then return false, "karakol adi bos" end
  local ex = Ctl.outposts[name]
  if ex and ex.server then return false, name .. " bir sunucu tarafindan yonetiliyor; ayarlari sunucudan yapin" end
  if not pos or not (pos.x and pos.y and pos.z) then return false, "koordinat eksik" end
  local o = Ctl.outposts[name]
  if not o then o = { name = name }; Ctl.outposts[name] = o; Ctl.log("Karakol eklendi: " .. name) end
  o.pos = { x = math.floor(pos.x), y = math.floor(pos.y), z = math.floor(pos.z) }
  o.dir = U.parseDir(dir) or o.dir or 0
  Ctl.dirty = true
  return true, o
end

function Ctl.outpostDel(name)
  if not Ctl.outposts[name or ""] then return false, "karakol yok: " .. tostring(name) end
  Ctl.outposts[name] = nil
  for _, u in pairs(Ctl.units) do if u.outpost == name then u.outpost = nil end end
  for _, sw in pairs(Ctl.swarms) do if sw.outpost == name then sw.outpost = nil end end
  Ctl.log("Karakol silindi: " .. name)
  Ctl.dirty = true
  return true
end

-- Otomatik kazinin bu karakolda siradaki bos bandi (y). Sifirlaninca karakolun 5 blok altindan baslar.
-- y verilirse siradaki kat o olur (ornegin ustteki katlar zaten kaziliysa daha derinden baslamak icin).
function Ctl.outpostResetDepth(name, y)
  local o = Ctl.outposts[name or ""]
  if not o then return false, "karakol yok: " .. tostring(name) end
  for _, e in ipairs(Ctl.autoEntities()) do
    if e.outpost == name then return false, e.name .. " bu karakolda otomatik kaziyor (once DURDUR)" end
  end
  if y ~= nil then
    y = math.floor(tonumber(y) or 0)
    if y > o.pos.y - 5 then return false, ("kat en fazla y=%d olabilir (karakolun 5 blok alti)"):format(o.pos.y - 5) end
    if y <= cfg.minY + 6 then return false, ("kat y=%d'den yukarida olmali (bedrock)"):format(cfg.minY + 6) end
  end
  o.autoNext = (y ~= nil and y ~= o.pos.y - 5) and y or nil
  for _, u in pairs(Ctl.units) do if u.outpost == name and u.auto then u.auto.band, u.auto.dir, u.auto.jobStarted = nil, nil, false end end
  for _, sw in pairs(Ctl.swarms) do if sw.outpost == name and sw.auto then sw.auto.band, sw.auto.dir, sw.auto.jobStarted = nil, nil, false end end
  Ctl.log("Karakol " .. name .. ": otomatik kazi " .. (y and ("y=" .. y .. " katindan baslayacak") or "derinligi sifirlandi"))
  Ctl.dirty = true
  return true
end

-- Karakol sunucusundan gelen kayit/durum
function Ctl.onStation(id, msg)
  if type(msg.name) ~= "string" or type(msg.dock) ~= "table" then return end
  local o = Ctl.outposts[msg.name]
  if not o then
    o = { name = msg.name }
    Ctl.outposts[msg.name] = o
    Ctl.log("Karakol sunucusu baglandi: " .. msg.name .. " (#" .. id .. ")")
  elseif o.server ~= id then
    Ctl.log("Karakol " .. msg.name .. " artik sunucu #" .. id .. " tarafindan yonetiliyor")
  end
  local changed = not U.eq(o.pos, msg.dock) or o.dir ~= msg.dir or #(o.points or {}) ~= #(msg.points or {})
  if (o.floor ~= false) ~= (msg.floor ~= false) then changed = true end
  o.pos, o.dir, o.server = msg.dock, msg.dir or 0, id
  o.floor = msg.floor ~= false
  o.points = msg.points or {}
  o.status = msg.status
  o.lastSeen = U.now()
  if o.status and o.status.warn and o.status.warn ~= o.lastWarn then
    Ctl.log("Karakol " .. o.name .. " uyari: " .. o.status.warn)
  end
  o.lastWarn = o.status and o.status.warn
  if changed then Ctl.dirty = true end
end

-- Birimi/suruyu karakola bagla (name nil -> baglantiyi kaldir)
function Ctl.attach(e, name)
  if name and not Ctl.outposts[name] then return false, "karakol yok: " .. tostring(name) end
  if not Ctl.isSwarm(e) and e.parent then return false, e.name .. " surude; karakolu suruye baglayin" end
  if e.outpost == name then return true end
  local st = e.state
  if st == "mining" or st == "deploying" or st == "recalling" or (e.auto and e.auto.on) then
    return false, e.name .. " calisiyor; karakol degistirmek icin once DURDUR"
  end
  e.outpost = name
  local list = Ctl.isSwarm(e) and e:groupList() or { e }
  for _, g in ipairs(list) do g.outpost = name end
  -- Karakol degisti: eski karakoldaki ilerleme yeni karakolda anlamsiz. Rota (s, baslangic) ve
  -- otomatik kazinin kat/yon kaydi sifirlanir; sonraki BASLAT yeni karakolun siradaki katindan baslar.
  if Ctl.isSwarm(e) then e.origin = nil end
  for _, u in ipairs(list) do
    u.s, u.d, u.resumeS, u.origin, u.routeDone, u.chainNext, u.laneLen = 0, 0, nil, nil, nil, nil, nil
    u.ops, u.busy, u.queue, u.queued = {}, {}, {}, {}
    u.autoResume = false
    if u.auto then u.auto.band, u.auto.dir, u.auto.jobStarted = nil, nil, false end
  end
  if e.auto then e.auto.band, e.auto.dir, e.auto.jobStarted, e.auto.nextFlip = nil, nil, false, nil end
  e.laneLen = nil
  Ctl.log(e.name .. " -> karakol " .. tostring(name or "yok") .. " (ilerleme sifirlandi)")
  Ctl.dirty = true
  return true
end

---------------------------------------------------------------- blok listeleri
function Ctl.pushLists()
  local entries = Blocks.export()
  for id in pairs(Ctl.members) do net.send(id, { t = "lists", entries = entries }) end
  Ctl.dirty = true
end

function Ctl.blockAdd(name, list, sym, color)
  local e, err = Blocks.add(name, list or "focus", sym, color)
  if not e then return false, err end
  Ctl.log("Blok listesi: " .. e.name .. " -> " .. e.list)
  Ctl.pushLists()
  return true, e
end

function Ctl.blockRemove(name)
  if not Blocks.remove(name) then return false, "listede yok: " .. tostring(name) end
  Ctl.log("Blok listeden cikarildi: " .. Blocks.norm(name))
  Ctl.pushLists()
  return true
end

function Ctl.blockSet(name, field, value)
  local e = Blocks.get(name)
  if not e then return false, "listede yok: " .. tostring(name) end
  if field == "list" then
    if not Blocks.LISTS[value] then return false, "liste: focus, good veya ignore" end
    e.list = value
  elseif field == "sym" then
    e.sym = tostring(value):sub(1, 1)
    if e.sym == "" then e.sym = Blocks.DEFAULT_SYM end
  elseif field == "color" then
    local c = type(value) == "number" and value or colors[value]
    if not c then return false, "renk: " .. table.concat(Blocks.COLOR_NAMES, " ") end
    e.color = c
  else
    return false, "alan: list | sym | color"
  end
  Blocks.rebuild()
  Ctl.pushLists()
  return true
end

-- Haritadaki kazilmamis focus/good bloklar
function Ctl.oreStats()
  local st = Map.oreStats(function(n) return Blocks.find(n) ~= nil end)
  local r = {}
  for n, c in pairs(st) do r[#r + 1] = { name = n, count = c, list = Blocks.classOf(n) } end
  table.sort(r, function(a, b) return a.count > b.count end)
  return r
end

---------------------------------------------------------------- komut satiri
local HELP = [[
KADEMELER: solo (1 miner) | grup (>=1 miner +
>=1 loader) | suru (>=2 grup, ust uste)
solo <ad> [id]           tek miner birimi
group <ad>               bos grup olustur
swarm <ad> <g1> <g2> ..  gruplardan suru kur
autoswarm <ad> [n]       bostakileri n gruba bol
swarm add <suru> <grup> [katman]  suruye grup ekle
swarm rm <suru> <grup>   suruden grup cikar
fill <ad>                bos turtle'lari ata
assign <ad> <slot> <id>  slot: leader L1-3 R1-3 M S1 S2
unassign <id>   del <ad>   list   units
set <ad> <anahtar> <deger>
  origin <x> <y> <z>|leader|clear  heading n|e|s|w
  grup: length spread detourMax loaderRadius ...
  suru: length layerGap maxLag
info <ad>
-- KAZI (asil yontem: otomatik) --
baslat <ad>              otomatik kaziyi baslat (karakol
  altinda kare, kat kat asagi)
durdur <ad>              kaziyi durdur, karakola don
auto                     otomatik kazi durumu
auto off <ad>            sadece otomatigi kapat (ekip
  su anki isine devam eder)
score [n|all]            son sefer raporu / tum zamanlar
alerts                   uyarilar (kayip/takili turtle..)
-- ELLE (otomatik kapaliyken) --
deploy|start|pause|recall|stop <ad>
reset <ad>               rotayi sifirla (bastan basla)
blocks                   focus / good listeleri
block add <ad> [focus|good|ignore] [simge] [renk]
block move <ad> focus|good|ignore
block del|move|sym|color <ad> [deger]
  (* joker: "*iron_ore", modlu: "create:zinc_ore")
outposts                 karakollari listele
outpost add <ad> <x> <y> <z> [yon]  (dock; alti: bosaltma
  sandigi, ustu: yakit sandigi; yon: park sirasi)
outpost move|dir|del <ad> ...
outpost depth <ad> <y|reset>  otomatik kazinin siradaki kati
attach <birim|suru> <karakol|none>
view [ad]                3B ASCII goruntuleyici
move <id> <x> <y> <z>    bir turtle'i elle gonder
update [id]              turtle kodunu uzaktan guncelle
update github [id]       turtle kodunu GitHub'dan (main) indirip gonder
log [n]   save   ores   exit]]

local function getEntity(name)
  local e = Ctl.entity(name)
  if not e then error("bulunamadi: " .. tostring(name), 0) end
  return e
end

local function getUnit(name)
  local u = Ctl.units[name or ""]
  if not u then error("solo/grup bulunamadi: " .. tostring(name), 0) end
  return u
end

local CMDS = {}

CMDS.help = function() print(HELP) end

CMDS.list = function()
  local ids = {}
  for id in pairs(Ctl.members) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local m = Ctl.members[id]
    term.setTextColor(U.online(m) and colors.lime or colors.red)
    print(("#%-4d %-6s %-12s F:%-6s %s %s"):format(id, tostring(m.kind), (m.unit or "-") .. "/" .. (m.slot or "-"),
      tostring(m.fuel), m.pos and U.key(m.pos) or "?", tostring(m.state)))
  end
  term.setTextColor(colors.white)
end

CMDS.units = function()
  for name, sw in pairs(Ctl.swarms) do
    term.setTextColor(colors.yellow)
    print(("SURU %-10s %-10s gruplar: %s"):format(name, sw.state, table.concat(sw.groups, ",")))
  end
  term.setTextColor(colors.white)
  for name, u in pairs(Ctl.units) do
    local on, tot = u:onlineCount()
    print(("%-5s %-10s %-10s uye %d/%d s=%d d=%d %s"):format(u.kind, name, u.state, on, tot, u.s, u.d,
      u.parent and ("<" .. u.parent) or ""))
  end
end
CMDS.swarms = CMDS.units

CMDS.solo = function(a)
  local u, err = Ctl.newUnit(a[1], "solo")
  if not u then error(err, 0) end
  if a[2] then
    local m = Ctl.members[tonumber(a[2])]
    if not m then error("turtle bulunamadi", 0) end
    local ok, e2 = Ctl.assign(u, "leader", m)
    if not ok then error(e2, 0) end
  else
    Ctl.fill(u)
  end
  print("Solo olusturuldu: " .. u.name .. " (lider #" .. tostring(u.slots.leader) .. ")")
end

CMDS.group = function(a)
  local u, err = Ctl.newUnit(a[1], "group")
  if not u then error(err, 0) end
  print("Grup olusturuldu: " .. u.name .. " ('fill " .. u.name .. "' ile doldurun)")
end
CMDS.new = CMDS.group

CMDS.swarm = function(a)
  if (a[1] == "add" or a[1] == "rm" or a[1] == "remove") and a[2] and Ctl.swarms[a[2]] then
    local sw = Ctl.swarms[a[2]]
    local ok, err
    if a[1] == "add" then ok, err = Ctl.swarmAddGroup(sw, a[3], a[4])
    else ok, err = Ctl.swarmRemoveGroup(sw, a[3]) end
    if not ok then error(err, 0) end
    print(sw.name .. " gruplari: " .. table.concat(sw.groups, ", "))
    return
  end
  local name = table.remove(a, 1)
  local sw, err = Ctl.newSwarm(name, a)
  if not sw then error(err, 0) end
  print("Suru olusturuldu: " .. sw.name)
end

CMDS.autoswarm = function(a)
  local sw, err = Ctl.autoSwarm(a[1], tonumber(a[2] or "2"))
  if not sw then error(err, 0) end
  print("Suru olusturuldu: " .. sw.name .. " -> " .. table.concat(sw.groups, ", "))
end

CMDS.del = function(a)
  local ok, err = Ctl.delete(getEntity(a[1]))
  print(ok and "Silindi" or ("Hata: " .. err))
end

CMDS.fill = function(a) print(Ctl.fill(getEntity(a[1])) .. " turtle atandi") end

CMDS.assign = function(a)
  local u = getUnit(a[1])
  local m = Ctl.members[tonumber(a[3] or "")]
  if not m then error("turtle bulunamadi", 0) end
  local ok, err = Ctl.assign(u, a[2], m)
  if not ok then error(err, 0) end
  print("Atandi")
end

CMDS.unassign = function(a)
  local m = Ctl.members[tonumber(a[1] or "")]
  if not m then error("turtle bulunamadi", 0) end
  Ctl.unassign(m)
  print("Cikarildi")
end

CMDS.set = function(a)
  local e = getEntity(a[1])
  local key = a[2]
  local ok, err
  if key == "origin" then
    if a[3] == "clear" then ok, err = Ctl.setOrigin(e, nil)
    elseif a[3] == "leader" then ok, err = Ctl.originFromLeader(e)
    else
      local x, y, z = tonumber(a[3]), tonumber(a[4]), tonumber(a[5])
      if not (x and y and z) then error("origin <x> <y> <z> | leader | clear", 0) end
      ok, err = Ctl.setOrigin(e, { x = x, y = y, z = z })
    end
  elseif key == "heading" then
    ok, err = Ctl.setHeading(e, a[3])
  else
    ok, err = Ctl.setCfg(e, key, a[3])
  end
  if not ok then error(err, 0) end
  print("Tamam")
end

CMDS.auto = function(a)
  if a[1] == "off" or a[1] == "kapat" then
    local e = getEntity(a[2])
    if not Ctl.autoOn(e) then print("Otomatik kazi zaten kapali"); return end
    Ctl.autoStop(e, "elle kapatildi")
    print("Kapatildi. Ekip su anki isine devam eder; eve dondurmek icin: durdur " .. e.name)
  elseif a[1] then
    local ok, err = Ctl.autoStart(a[1])
    if not ok then error(err, 0) end
    print("Otomatik kazi acildi: " .. a[1])
  else
    local any = false
    for _, e in pairs(Ctl.units) do
      if not e.parent and e.auto then any = true end
    end
    for _, e in pairs(Ctl.swarms) do if e.auto then any = true end end
    if not any then print("Otomatik kazi kullanilmadi. baslat <ad> ile acin"); return end
    local list = {}
    for _, e in pairs(Ctl.units) do if not e.parent and e.auto then list[#list + 1] = e end end
    for _, e in pairs(Ctl.swarms) do if e.auto then list[#list + 1] = e end end
    for _, e in ipairs(list) do
      local I = Ctl.autoInfo(e)
      print(("%-10s %-6s y=%-4s serit %s/%s %-5s kare %s gen %s biten %d deneme %d %s"):format(e.name, I.on and "ACIK" or "kapali",
        tostring(I.y or "-"), tostring(I.lane or "-"), tostring(I.lanes or "-"), tostring(I.dirName or "-"),
        tostring(I.size or "-"), tostring(I.width or "-"), I.routes, I.retries, e.state))
    end
  end
end

CMDS.baslat = function(a)
  local ok, err = Ctl.autoStart(a[1])
  if not ok then error(err, 0) end
  print("Otomatik kazi basladi: " .. a[1])
end

CMDS.durdur = function(a)
  local ok, msg = Ctl.stopTeam(getEntity(a[1]))
  if not ok then error(msg, 0) end
  print(msg or "Ekip karakola donuyor; varinca sefer raporu gosterilir")
end

local function printReport(r)
  term.setTextColor(colors.yellow)
  print(("SEFER RAPORU %s  (%s)  %s"):format(r.name, r.date or "", r.why))
  term.setTextColor(colors.white)
  print(("Sure %s  blok %s  cevher %s  damar %s  yakit %s  yol %s  PUAN %s"):format(U.dur(r.dur), U.num(r.tot.mined),
    U.num(r.tot.ores), U.num(r.tot.veins), U.num(r.tot.fed), U.num(r.tot.dist), U.num(r.tot.points)))
  for i, row in ipairs(r.rows) do
    print(("%2d. #%-4d %-10s blok %-6s cevher %-4s yakit %-4s puan %s"):format(i, row.id,
      (row.group and (row.group .. "/") or "") .. tostring(row.slot), U.num(row.mined), U.num(row.ores), U.num(row.fed),
      U.num(row.points)))
  end
  for _, t in ipairs(Score.titles(r)) do print("  * " .. t.title .. ": #" .. t.row.id .. " " .. tostring(t.row.slot)) end
end

CMDS.score = function(a)
  if a[1] == "all" then
    for i, row in ipairs(Score.allTime(Ctl)) do
      print(("%2d. #%-4d %-6s blok %-7s cevher %-5s yakit %-5s puan %s"):format(i, row.id, tostring(row.kind),
        U.num(row.mined), U.num(row.ores), U.num(row.fed), U.num(row.points)))
    end
    return
  end
  local n = tonumber(a[1] or "") or 1
  local r = Score.reports[#Score.reports - n + 1]
  if not r then print("Henuz sefer raporu yok (ekip karakola donunce olusur)"); return end
  printReport(r)
end

CMDS.alerts = function()
  if #Watch.list == 0 then print("Uyari yok, her sey yolunda."); return end
  for _, al in ipairs(Watch.list) do
    term.setTextColor(al.sev == "crit" and colors.red or (al.sev == "warn" and colors.orange or colors.lightBlue))
    print(("[%s] %s"):format(al.sev == "crit" and "KRITIK" or (al.sev == "warn" and "UYARI" or "bilgi"), al.text))
    if al.hint then term.setTextColor(colors.lightGray); print("   " .. al.hint) end
  end
  term.setTextColor(colors.white)
end

CMDS.reset = function(a)
  local ok, err = Ctl.resetRoute(getEntity(a[1]))
  if not ok then error(err, 0) end
  print("Rota sifirlandi; DEPLOY/START liderin konumundan baslar")
end

CMDS.outposts = function()
  local any = false
  for n, o in pairs(Ctl.outposts) do
    any = true
    local users = {}
    for un, u in pairs(Ctl.units) do if u.outpost == n and not u.parent then users[#users + 1] = un end end
    for sn, sw in pairs(Ctl.swarms) do if sw.outpost == n then users[#users + 1] = "#" .. sn end end
    print(("%-10s %s yon:%s  bagli: %s"):format(n, U.key(o.pos), U.dirName(o.dir), table.concat(users, ",")))
    if o.server then
      local on = o.lastSeen and (U.now() - o.lastSeen) < 15
      local st = o.status or {}
      print(("   sunucu #%d %s  yakit:%s  depo bos:%s/%s  bekleyen:%s%s"):format(o.server, on and "cevrimici" or "CEVRIMDISI",
        tostring(st.fuel or "?"), tostring(st.storageFree or "?"), tostring(st.storageSlots or "?"), tostring(st.pending or "?"),
        st.warn and ("  UYARI: " .. st.warn) or ""))
      for _, p in ipairs(o.points or {}) do
        print(("   #%d %-7s %s %s%s"):format(p.id, p.type, U.key(p.pos), p.side, p.stock and ("  yakit:" .. p.stock) or ""))
      end
    else
      print("   basit karakol: dock alti bosaltma, ustu yakit")
    end
  end
  if not any then print("Karakol yok. outpost add <ad> <x> <y> <z> [yon]") end
end

CMDS.outpost = function(a)
  local sub, name = a[1], a[2]
  local ok, err
  if sub == "add" or sub == "move" then
    local x, y, z = tonumber(a[3]), tonumber(a[4]), tonumber(a[5])
    if not (x and y and z) then error("outpost " .. sub .. " <ad> <x> <y> <z> [north|east|south|west]", 0) end
    if sub == "move" and not Ctl.outposts[name or ""] then error("karakol yok", 0) end
    ok, err = Ctl.outpostSet(name, { x = x, y = y, z = z }, a[6])
  elseif sub == "dir" then
    local o = Ctl.outposts[name or ""]
    if not o then error("karakol yok", 0) end
    ok, err = Ctl.outpostSet(name, o.pos, a[3])
  elseif sub == "del" then ok, err = Ctl.outpostDel(name)
  elseif sub == "depth" then
    if a[3] == "reset" then ok, err = Ctl.outpostResetDepth(name)
    elseif tonumber(a[3]) then ok, err = Ctl.outpostResetDepth(name, tonumber(a[3]))
    else
      local o = Ctl.outposts[name or ""]
      if not o then error("karakol yok", 0) end
      print("Siradaki kat: y=" .. (o.autoNext or (o.pos.y - 5)) .. "   (outpost depth <ad> <y|reset>)")
      return
    end
  else error("outpost add|move|dir|del|depth", 0) end
  if not ok then error(err, 0) end
  print("Tamam")
end

-- Elle yonlendirme: move <id> <x> <y> <z>
CMDS.move = function(a)
  local m = Ctl.members[tonumber(a[1] or "")]
  local x, y, z = tonumber(a[2]), tonumber(a[3]), tonumber(a[4])
  if not m then error("turtle bulunamadi", 0) end
  if not (x and y and z) then error("move <id> <x> <y> <z>", 0) end
  Ctl.command(m, "goto", { pos = { x = x, y = y, z = z } })
  print("#" .. m.id .. " -> " .. x .. "," .. y .. "," .. z)
end

CMDS.attach = function(a)
  local e = getEntity(a[1])
  local name = a[2]
  if name == "none" or name == "yok" then name = nil end
  local ok, err = Ctl.attach(e, name)
  if not ok then error(err, 0) end
  print(name and (e.name .. " -> karakol " .. name) or (e.name .. " karakoldan ayrildi"))
end

CMDS.blocks = function()
  for _, list in ipairs({ "focus", "good", "ignore" }) do
    term.setTextColor(colors.yellow)
    print(({ focus = "FOCUS (aranir, asla atilmaz):", good = "GOOD TO HAVE (tutulur, envanter dolunca atilir):",
      ignore = "IGNORE (listede durur, yokmus gibi davranilir):" })[list])
    for _, e in ipairs(Blocks.entries) do
      if e.list == list then
        term.setTextColor(e.color)
        write(" ['" .. e.sym .. "'] ")
        term.setTextColor(colors.white)
        print(e.name .. "  (" .. Blocks.colorName(e.color) .. ")")
      end
    end
  end
  term.setTextColor(colors.lightGray)
  print("Listede olmayan her esya (yakit haric) aninda atilir.")
  term.setTextColor(colors.white)
end

CMDS.block = function(a)
  local sub, name = a[1], a[2]
  local ok, err
  if sub == "add" then
    if not name then error("block add <ad> [focus|good|ignore] [simge] [renk]", 0) end
    local color = a[5] and colors[a[5]]
    if a[5] and not color then error("renk: " .. table.concat(Blocks.COLOR_NAMES, " "), 0) end
    ok, err = Ctl.blockAdd(name, a[3] or "focus", a[4] and a[4]:sub(1, 1), color)
  elseif sub == "del" then ok, err = Ctl.blockRemove(name)
  elseif sub == "move" then ok, err = Ctl.blockSet(name, "list", a[3])
  elseif sub == "sym" then ok, err = Ctl.blockSet(name, "sym", a[3] or " ")
  elseif sub == "color" then ok, err = Ctl.blockSet(name, "color", a[3])
  elseif sub == "reset" then Blocks.defaults(); Ctl.pushLists(); ok = true
  else error("block add|del|move|sym|color|reset", 0) end
  if not ok then error(err, 0) end
  print("Tamam")
end

local function cfgLine(c)
  local keys = {}
  for k in pairs(c) do keys[#keys + 1] = k end
  table.sort(keys)
  local line = ""
  for _, k in ipairs(keys) do line = line .. k .. "=" .. tostring(c[k]) .. " " end
  return line
end

CMDS.info = function(a)
  local e = getEntity(a[1])
  if Ctl.isSwarm(e) then
    print("SURU " .. e.name .. ": " .. e.state .. " - " .. e.msg .. "  karakol: " .. tostring(e.outpost or "-"))
    print("Baslangic: " .. (e.origin and U.key(e.origin) or "-") .. " yon " .. U.dirName(e.heading))
    print(cfgLine(e.cfg))
    for i, g in ipairs(e:groupList()) do
      local on, tot = g:onlineCount()
      print(("  katman %d: %-10s %-9s y=%s s=%d uye %d/%d"):format(i, g.name, g.state,
        g.origin and tostring(g.origin.y) or "?", g.s, on, tot))
    end
    return
  end
  print(e.kind:upper() .. " " .. e.name .. ": " .. e.state .. " - " .. e.msg .. (e.parent and (" (suru " .. e.parent .. ")") or ""))
  print("Baslangic: " .. (e.origin and U.key(e.origin) or "-") .. " yon " .. U.dirName(e.heading)
    .. "  karakol: " .. tostring(e.outpost or "-"))
  print(("s=%d d=%d damar=%d atlanan=%d adim=%d"):format(e.s, e.d, e.stats.veins, e.stats.skipped, e.stats.steps))
  if e.auto then
    local I = Ctl.autoInfo(e)
    print(("Otomatik: %s  y=%s serit %s/%s %s  biten rota %d"):format(I.on and "ACIK" or "kapali", tostring(I.y or "-"),
      tostring(I.lane or "-"), tostring(I.lanes or "-"), tostring(I.dirName or "-"), I.routes))
  end
  print(cfgLine(e.cfg))
  for _, slot in ipairs(e:slotList()) do
    local m = e:member(slot)
    if m then print(("  %-6s #%d %s"):format(slot, m.id, U.online(m) and "online" or "OFFLINE")) end
  end
end

for _, act in ipairs({ "deploy", "start", "pause", "recall", "stop" }) do
  CMDS[act] = function(a)
    local ok, err = Ctl.action(getEntity(a[1]), act)
    print(ok and "Tamam" or ("Hata: " .. tostring(err)))
  end
end

CMDS.log = function(a)
  local n = tonumber(a[1] or "") or 15
  for i = math.max(1, #Ctl.logs - n + 1), #Ctl.logs do print(Ctl.logs[i]) end
end

CMDS.save = function() Ctl.save(); print("Kaydedildi") end

CMDS.ores = function()
  local st = Ctl.oreStats()
  print("Haritadaki (kazilmamis) focus/good bloklar:")
  for _, r in ipairs(st) do print(("  %-5s %-26s %d"):format(r.list, r.name, r.count)) end
  print("Bilinen hucre: " .. Map.known)
end

-- 3B ASCII goruntuleyici (terminalde, klavyeyle)
CMDS.view = function(a)
  local e = a[1] and getEntity(a[1])
  local u = e and (Ctl.isSwarm(e) and e:groupList()[1] or e)
  local function leaderPos()
    local L = u and u:member("leader")
    if L and L.pos then return L.pos, u.heading or L.dir end
    for _, m in pairs(Ctl.members) do if m.pos then return m.pos, m.dir end end
  end
  local lp, lh = leaderPos()
  local cam = (u and lp) and R3.newOrbit({ x = lp.x + 0.5, y = lp.y + 0.5, z = lp.z + 0.5 }, 12, lh) or R3.defaultCamera(lp, lh)
  local color = term.isColor and term.isColor()
  local HELP = {
    orbit = "oklar:don W/S:yakin/uzak A/D/R/F:kaydir C:merkez L:lider M:mod X:xray Z:detay Q:cikis",
    fly = "WASD:yuru oklar:bak R/F:yukari/asagi C:merkez L:lider M:mod X:xray Z:detay Q:cikis",
  }
  while true do
    local W, H = term.getSize()
    local frame = R3.render(cam, W, H - 1, R3.occupancy(Ctl.members), color)
    R3.blit(term, frame, 1)
    term.setCursorPos(1, H)
    term.setBackgroundColor(colors.gray)
    term.setTextColor(colors.yellow)
    term.clearLine()
    local info = cam.mode == "orbit" and ("ORBIT d=%d "):format(math.floor(cam.dist))
      or ("%d,%d,%d "):format(math.floor(cam.x), math.floor(cam.y), math.floor(cam.z))
    term.write((info .. (cam.xray and "XRAY " or "") .. "| " .. HELP[cam.mode]):sub(1, W))
    term.setBackgroundColor(colors.black)
    local timer = os.startTimer(3)
    local ev, k
    repeat
      ev, k = os.pullEvent()
    until (ev == "key") or (ev == "timer" and k == timer)
    if ev == "key" then
      local st = math.max(1, math.floor((cam.dist or 12) / 6))
      if k == keys.q then break
      elseif k == keys.c then R3.focusMap(cam)
      elseif k == keys.l then local p = leaderPos(); if p then R3.focusPoint(cam, p, 12) end
      elseif k == keys.m then R3.toggleMode(cam)
      elseif k == keys.x then cam.xray = not cam.xray
      elseif k == keys.z then cam.res = (cam.res == 1) and 2 or 1
      elseif cam.mode == "orbit" then
        if k == keys.left then R3.orbit(cam, -math.pi / 12, 0)
        elseif k == keys.right then R3.orbit(cam, math.pi / 12, 0)
        elseif k == keys.up then R3.orbit(cam, 0, -0.15)
        elseif k == keys.down then R3.orbit(cam, 0, 0.15)
        elseif k == keys.w then R3.zoom(cam, 0.8)
        elseif k == keys.s then R3.zoom(cam, 1.25)
        elseif k == keys.a then R3.pan(cam, -st, 0)
        elseif k == keys.d then R3.pan(cam, st, 0)
        elseif k == keys.r then R3.pan(cam, 0, st)
        elseif k == keys.f then R3.pan(cam, 0, -st) end
      else
        if k == keys.w then R3.move(cam, 1, 0, 0)
        elseif k == keys.s then R3.move(cam, -1, 0, 0)
        elseif k == keys.a then R3.move(cam, 0, -1, 0)
        elseif k == keys.d then R3.move(cam, 0, 1, 0)
        elseif k == keys.r then R3.move(cam, 0, 0, 1)
        elseif k == keys.f then R3.move(cam, 0, 0, -1)
        elseif k == keys.left then R3.turn(cam, -math.pi / 12, 0)
        elseif k == keys.right then R3.turn(cam, math.pi / 12, 0)
        elseif k == keys.up then R3.turn(cam, 0, 0.15)
        elseif k == keys.down then R3.turn(cam, 0, -0.15) end
      end
    end
  end
  os.pullEvent("char")  -- 'q' karakterinin komut satirina dusmesini engelle
  term.setBackgroundColor(colors.black)
  term.setTextColor(colors.white)
  term.clear()
  term.setCursorPos(1, 1)
end

-- Uzaktan ajan guncelleme: /hivemind/agent_src/ altindaki dosyalari turtle'lara gonderir
-- (turtle'da /hivemind/<ayni yol> olarak yazilir, sonra turtle yeniden baslar).
-- Not: sadece 'ver' >= 2 olan (bu ozelligi bilen) turtle'lar guncellenebilir.
-- Turtle'in calistirdigi dosyalar (install.lua: common + turtleFiles)
local AGENT_FILES = { "lib/util.lua", "lib/config.lua", "lib/net.lua", "lib/blocks.lua", "lib/nav.lua", "agent.lua" }
local GITHUB_BASE = "https://raw.githubusercontent.com/C47R4/ComputerCraft/main/hivemind/"

-- GitHub'dan turtle dosyalarini /hivemind/agent_src/ altina indir. Hepsi inmezse hicbir sey yazilmaz.
local function fetchAgentSrc()
  if not http then error("http kapali (computercraft-server.toml: http.enabled)", 0) end
  local got = {}
  for _, f in ipairs(AGENT_FILES) do
    write("  " .. f .. " ... ")
    local res, err = http.get(GITHUB_BASE .. f .. "?t=" .. os.epoch("utc"))
    if not res then print("HATA"); error("indirilemedi: " .. f .. " (" .. tostring(err) .. ")", 0) end
    got[f] = res.readAll()
    res.close()
    print(#got[f] .. " bayt")
  end
  local root = "/hivemind/agent_src"
  for _, f in ipairs(AGENT_FILES) do
    local path = fs.combine(root, f)
    fs.makeDir(fs.getDir(path))
    local h = fs.open(path, "w")
    if not h then error("yazilamadi: " .. path .. " (disk dolu?)", 0) end
    h.write(got[f])
    h.close()
  end
end

CMDS.update = function(a)
  local root = "/hivemind/agent_src"
  if a[1] == "github" then
    table.remove(a, 1)
    print("GitHub'dan indiriliyor (main)...")
    fetchAgentSrc()
  end
  if not fs.isDir(root) then error(root .. " klasoru yok ('update github' ile indirin)", 0) end
  local files = {}
  local function walk(dir, rel)
    for _, n in ipairs(fs.list(dir)) do
      local p = fs.combine(dir, n)
      if fs.isDir(p) then walk(p, rel .. n .. "/")
      else
        local f = fs.open(p, "r")
        files["/hivemind/" .. rel .. n] = f.readAll()
        f.close()
      end
    end
  end
  walk(root, "")
  local only = tonumber(a[1] or "")
  local n = 0
  for id, m in pairs(Ctl.members) do
    if (not only or id == only) and U.online(m) then
      if (m.ver or 1) < 2 then
        printError("#" .. id .. " eski ajan: uzaktan guncellenemez, bir kez elle reboot edin")
      else
        net.send(id, { t = "update", files = files })
        n = n + 1
      end
    end
  end
  print(n .. " turtle'a guncelleme gonderildi")
end

CMDS.exit = function() Sched.stop() end

local function shellTask()
  print("Hivemind kontrolcu hazir. 'help' yazin.")
  local history = {}
  while true do
    term.setTextColor(colors.yellow)
    write("hive> ")
    term.setTextColor(colors.white)
    local line = read(nil, history)
    if line and line ~= "" then
      history[#history + 1] = line
      local args = U.split(line)
      local c = table.remove(args, 1)
      local f = CMDS[c]
      if not f then
        printError("Bilinmeyen komut. 'help' yazin.")
      else
        local ok, err = pcall(f, args)
        if not ok then printError(tostring(err)) end
      end
    end
  end
end

---------------------------------------------------------------- gorevler
local function receiverTask()
  while true do
    local id, msg = net.receive()
    local ok, err = pcall(Ctl.handle, id, msg)
    if not ok then Ctl.log("Mesaj hatasi: " .. tostring(err)) end
  end
end

local function autoTask()
  while true do
    os.sleep(2)
    local ok, err = pcall(Ctl.autoTick)
    if not ok then
      Ctl.autoInternal = false
      Ctl.log("Oto hata: " .. tostring(err))
    end
  end
end

local function watchTask()
  os.sleep(5)   -- acilista turtle'larin bildirim gondermesini bekle
  while true do
    local ok, err = pcall(Watch.tick, Ctl)
    if not ok then Ctl.log("Gozcu hatasi: " .. tostring(err)) end
    os.sleep(3)
  end
end

local function saverTask()
  while true do
    os.sleep(cfg.saveInterval)
    local ok, err = pcall(Ctl.save)
    if not ok then Ctl.log("Kayit hatasi: " .. tostring(err)) end
  end
end

---------------------------------------------------------------- baslangic
term.clear()
term.setCursorPos(1, 1)
print("== HIVEMIND KONTROLCU #" .. os.getComputerID() .. " ==")
Map.init(cfg.mapDir)
Ctl.load()
Score.load()
net.open()
rednet.host(cfg.protocol, cfg.controllerHost)
net.broadcast({ t = "hello_req" })

Sched.spawn(receiverTask, "net")
Sched.spawn(saverTask, "save")
Sched.spawn(function() ViewSrv.task(Ctl) end, "view")   -- cep bilgisayari izleyicisi (salt okunur)
Sched.spawn(autoTask, "auto")
Sched.spawn(watchTask, "watch")
Sched.spawn(function() Panel.run(Ctl) end, "panel")
Sched.spawn(shellTask, "shell")
for name, u in pairs(Ctl.units) do
  Sched.spawn(function() u:run() end, "unit:" .. name)
end
for name, sw in pairs(Ctl.swarms) do
  Sched.spawn(function() sw:run() end, "swarm:" .. name)
end

Sched.run()
print("Kaydediliyor...")
Ctl.save()
rednet.unhost(cfg.protocol)
print("Kontrolcu kapandi.")
