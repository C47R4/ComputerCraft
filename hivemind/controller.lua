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
local Outpost = require("lib.outpost")
local Panel = require("lib.panel")
local R3 = require("lib.render3d")

local Ctl = { members = {}, units = {}, swarms = {}, outposts = {}, nextCmd = 0, logs = {}, dirty = false }
Ctl.Unit, Ctl.Swarm, Ctl.Blocks, Ctl.Map = Unit, Swarm, Blocks, Map

---------------------------------------------------------------- log
function Ctl.log(msg)
  local line = os.date("%H:%M:%S") .. " " .. msg
  Ctl.logs[#Ctl.logs + 1] = line
  if #Ctl.logs > 100 then table.remove(Ctl.logs, 1) end
  local f = fs.open("/hivemind/log.txt", "a")
  if f then f.writeLine(line); f.close() end
end

---------------------------------------------------------------- kalicilik
function Ctl.save()
  local data = { units = {}, swarms = {}, members = {}, blocks = Blocks.export(), mapBounds = Map.bounds, outposts = {} }
  for n, o in pairs(Ctl.outposts) do
    data.outposts[n] = { name = o.name, pos = o.pos, dir = o.dir, server = o.server, points = o.points,
      growth = o.growth, birth = o.birth, alloc = o.alloc }
  end
  for name, u in pairs(Ctl.units) do data.units[name] = u:serialize() end
  for name, sw in pairs(Ctl.swarms) do data.swarms[name] = sw:serialize() end
  for id, m in pairs(Ctl.members) do
    data.members[id] = { id = id, label = m.label, kind = m.kind, pos = m.pos, dir = m.dir }
  end
  local f = fs.open(cfg.stateFile, "w")
  f.write(textutils.serialize(data))
  f.close()
  Map.save()
  Ctl.dirty = false
end

function Ctl.load()
  if not fs.exists(cfg.stateFile) then return end
  local f = fs.open(cfg.stateFile, "r")
  local data = textutils.unserialize(f.readAll())
  f.close()
  if type(data) ~= "table" then return end
  if data.blocks then Blocks.import(data.blocks) end
  if data.mapBounds then Map.bounds = data.mapBounds end
  for n, o in pairs(data.outposts or {}) do
    Ctl.outposts[n] = { name = n, pos = o.pos, dir = o.dir or 0, server = o.server, points = o.points,
      growth = o.growth, birth = o.birth, alloc = o.alloc }
  end
  for id, m in pairs(data.members or {}) do
    Ctl.members[id] = { id = id, label = m.label, kind = m.kind, pos = m.pos, dir = m.dir, lastDone = 0 }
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
end

---------------------------------------------------------------- komut / yol
function Ctl.command(m, op, params)
  local id = math.max(Ctl.nextCmd + 1, os.epoch("utc"))
  Ctl.nextCmd = id
  local msg = params or {}
  msg.t, msg.id, msg.op = "cmd", id, op
  m.lastCmd = msg
  m.pending = id
  net.send(m.id, msg)
  return id
end

-- avoidId verilirse diger turtle'larin durdugu hucrelerden kacinilir (hedef haric)
function Ctl.path(from, to, max, avoidId)
  if not from or not to then return {}, false end
  local pass = Map.passable
  if avoidId then
    local occ = {}
    for id, m in pairs(Ctl.members) do
      if id ~= avoidId and m.pos and U.online(m) then occ[U.key(m.pos)] = true end
    end
    occ[U.key(to)] = nil
    pass = function(x, y, z) return not occ[x .. "," .. y .. "," .. z] and Map.passable(x, y, z) end
  end
  return AStar.find(from, to, pass, max or cfg.astarMax)
end

---------------------------------------------------------------- mesajlar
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
    m.kind, m.label, m.pos, m.dir = msg.kind, msg.label, msg.pos, msg.dir
    m.fuel, m.fuelItems, m.free, m.full = msg.fuel, msg.fuelItems, msg.free, msg.full
    m.state, m.ores, m.mined = msg.state, msg.ores, msg.mined
    m.lastSeen = U.now()
    if not m.unit and type(m.label) == "string" and m.label:sub(1, 8) == "hm-born-" and not m.bornAt then
      m.bornAt = m.label:sub(9)
      Ctl.log("Yeni dogan turtle #" .. id .. " (karakol " .. m.bornAt .. ")")
    end
    if msg.t == "hello" then
      net.send(id, { t = "role", swarm = m.unit, slot = m.slot })
      net.send(id, { t = "lists", entries = Blocks.export() })
      if m.pending and m.lastCmd then net.send(id, m.lastCmd) end
    end
  elseif not m then
    net.send(id, { t = "hello_req" })
  elseif msg.t == "ack" then
    m.lastSeen = U.now()
    if msg.pos then m.pos = msg.pos end
    if msg.dir then m.dir = msg.dir end
    if msg.fuel then m.fuel = msg.fuel end
    if msg.id >= (m.lastDone or 0) then
      m.lastDone, m.lastOk, m.lastWhy = msg.id, msg.ok, msg.why
    end
    if m.pending == msg.id then m.pending = nil end
  elseif msg.t == "blocked" and type(msg.target) == "table" then
    m.lastSeen = U.now()
    if msg.pos then m.pos = msg.pos end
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

function Ctl.unassign(m)
  local u = m.unit and Ctl.units[m.unit]
  if u and u.slots[m.slot] == m.id then u.slots[m.slot] = nil end
  m.unit, m.slot = nil, nil
  net.send(m.id, { t = "role" })
  Ctl.dirty = true
end

function Ctl.delete(e)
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

-- Birim (solo/grup) eylemleri
function Ctl.unitAction(u, act)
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
      if not u.origin then return false, "once deploy edin" end
      u:setState("mining", "Kazi basladi")
    elseif st == "deploying" then
      u.autoStart = true
    end
  elseif act == "pause" then
    u:setState("paused", "Duraklatildi")
  elseif act == "recall" then
    if not u.origin then return false, "birim hic yerlesmedi" end
    u.autoResume = false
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

function Ctl.action(e, act)
  if Ctl.isSwarm(e) then return e:action(act) end
  return Ctl.unitAction(e, act)
end

---------------------------------------------------------------- ayarlar (panel + terminal ortak)
function Ctl.lockedKey(e, key)
  return not Ctl.isSwarm(e) and e.parent ~= nil and (key == "origin" or key == "heading" or key == "length")
end

function Ctl.setOrigin(e, pos)
  if Ctl.lockedKey(e, "origin") then return false, e.name .. " surude; ayari suruye yapin" end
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

function Ctl.setHeading(e, d)
  if Ctl.lockedKey(e, "heading") then return false, e.name .. " surude; ayari suruye yapin" end
  d = U.parseDir(d)
  if not d then return false, "yon: north/east/south/west" end
  e.heading = d
  Ctl.dirty = true
  return true
end

function Ctl.setCfg(e, key, v)
  if Ctl.lockedKey(e, key) then return false, e.name .. " surude; ayari suruye yapin" end
  if e.cfg[key] == nil then return false, "bilinmeyen anahtar: " .. tostring(key) end
  v = tonumber(v)
  if not v then return false, "sayi bekleniyor" end
  e.cfg[key] = v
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
  o.pos, o.dir, o.server = msg.dock, msg.dir or 0, id
  o.points = msg.points or {}
  o.status = msg.status
  o.birth = msg.birth
  if msg.repl then
    local prev = o.repl and o.repl.built
    o.repl = msg.repl
    if prev and msg.repl.built and msg.repl.built > prev then
      Ctl.log("Karakol " .. o.name .. " yeni bir turtle uretti (" .. msg.repl.built .. "/" .. tostring(msg.repl.max) .. ")")
    end
    if o.repl.err and o.repl.err ~= o.lastReplErr then Ctl.log("Karakol " .. o.name .. " cogalma hatasi: " .. o.repl.err) end
    o.lastReplErr = o.repl.err
    Ctl.syncGrowBlocks()
  end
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
  e.outpost = name
  if Ctl.isSwarm(e) then for _, g in ipairs(e:groupList()) do g.outpost = name end end
  Ctl.dirty = true
  return true
end

---------------------------------------------------------------- cogalma / buyume
local GROWTH_DEFAULTS = { enabled = false, groups = true, solo = true, length = 48, seq = 0 }

function Ctl.growthOf(o)
  o.growth = o.growth or {}
  for k, v in pairs(GROWTH_DEFAULTS) do if o.growth[k] == nil then o.growth[k] = v end end
  return o.growth
end

-- Cogalma icin miner'larin getirmesi gereken yigin malzemeler (kotali).
-- Sadece bir karakol o malzemenin eksik oldugunu bildirince listeye eklenir, eksik kapaninca kalkar;
-- boylece miner'lar gereksiz kirik tas tasimaz.
local GROW_BLOCKS = {
  cobblestone = { name = "cobblestone", keep = 32 },
  sand = { name = "sand", keep = 32 },
  ["#log"] = { name = "*_log", keep = 32 },
}

function Ctl.syncGrowBlocks()
  local want = {}
  for _, o in pairs(Ctl.outposts) do
    if o.growth and o.growth.enabled and o.repl and o.repl.missing then
      for k in pairs(o.repl.missing) do
        local b = GROW_BLOCKS[k]
        if b then want[b.name] = b end
      end
    end
  end
  local changed = false
  for i = #Blocks.entries, 1, -1 do
    local e = Blocks.entries[i]
    if e.auto and not want[e.name] then table.remove(Blocks.entries, i); changed = true end
  end
  for name, b in pairs(want) do
    if not Blocks.get(name) then Blocks.add(name, "good", nil, nil, b.keep, true); changed = true end
  end
  if changed then
    Blocks.rebuild()
    Ctl.pushLists()
    local names = {}
    for n in pairs(want) do names[#names + 1] = n end
    Ctl.log("Cogalma malzeme listesi: " .. (#names > 0 and table.concat(names, ", ") or "(bos)"))
  end
end

function Ctl.setGrowth(o, on)
  local g = Ctl.growthOf(o)
  g.enabled = on and true or false
  Ctl.syncGrowBlocks()
  if o.server then net.send(o.server, { t = "station_cmd", name = o.name, repl = g.enabled }) end
  Ctl.log("Karakol " .. o.name .. " cogalma " .. (g.enabled and "ACIK" or "KAPALI"))
  Ctl.dirty = true
  return true
end

function Ctl.stationCmd(o, fields)
  if not o.server then return false, "bu karakolun sunucusu yok" end
  fields.t, fields.name = "station_cmd", o.name
  net.send(o.server, fields)
  return true
end

-- Karakolda bir birime (ya da yedek bloguna) kalici park blogu ayir: 0, 10, 20, ...
function Ctl.outpostBase(o, name)
  o.alloc = o.alloc or {}
  if o.alloc[name] then return o.alloc[name] end
  local used = {}
  for n, b in pairs(o.alloc) do
    if Ctl.units[n] or n:sub(1, 2) == "__" then used[b] = true else o.alloc[n] = nil end
  end
  local b = 0
  while used[b] do b = b + Outpost.PER_UNIT end
  o.alloc[name] = b
  Ctl.dirty = true
  return b
end

local function attachedUnits(o)
  local r = {}
  for _, u in pairs(Ctl.units) do
    local sw = u.parent and Ctl.swarms[u.parent]
    if u.outpost == o.name or (sw and sw.outpost == o.name) then r[#r + 1] = u end
  end
  return r
end

local function reserveOf(o)
  local r = {}
  for _, m in pairs(Ctl.members) do
    if m.bornAt == o.name and not m.unit and m.reserveIdx and U.online(m) then r[#r + 1] = m end
  end
  table.sort(r, function(a, b) return a.id < b.id end)
  return r
end

-- Birim karakola dondugunde bos miner slotlarini yedekteki yeni turtle'larla doldur
function Ctl.fillFromReserve(u, o)
  if u.kind ~= "group" then return 0 end
  local res = reserveOf(o)
  local n = 0
  for _, slot in ipairs(Unit.MINERS) do
    if not u.slots[slot] and #res > 0 then
      local m = table.remove(res, 1)
      Ctl.assign(u, slot, m)
      m.bornAt, m.reserveIdx = nil, nil
      n = n + 1
    end
  end
  if n > 0 then Ctl.log("[" .. u.name .. "] karakoldaki " .. n .. " yeni turtle gruba katildi") end
  return n
end

local function waitCmd(m, id, timeout)
  local deadline = U.now() + timeout
  while U.now() < deadline do
    if (m.lastDone or 0) >= id then return m.lastOk ~= false end
    os.sleep(0.2)
  end
  return false
end

-- Yeni dogani dogum hucresinden karakolun yedek park yerine gotur
local function parkNewborn(o, m)
  local used = {}
  for _, r in pairs(Ctl.members) do if r.bornAt == o.name and r.reserveIdx then used[r.reserveIdx] = true end end
  local i = 1
  while used[i] do i = i + 1 end
  local k = Ctl.outpostBase(o, "__yedek" .. math.ceil(i / Outpost.PER_UNIT)) + ((i - 1) % Outpost.PER_UNIT) + 1
  local j = Outpost.laneIndex(o, m.pos)
  if not j then
    Ctl.log("Yeni turtle #" .. m.id .. " seride bitisik degil, yerinde bekliyor")
    m.reserveIdx = -1
    return
  end
  local owner = "dogum:" .. m.id
  local t0 = U.now()
  while o.lockedBy and o.lockedBy ~= owner and U.now() - (o.lockedAt or 0) < 600 do
    if U.now() - t0 > 600 then return end
    os.sleep(0.5)
  end
  o.lockedBy, o.lockedAt = owner, U.now()
  local target = Outpost.park(o, k)
  local id = Ctl.command(m, "goto", { pos = target, path = Outpost.route(o, { pos = m.pos, j = j }, { pos = target, j = k }), face = o.dir })
  local ok = waitCmd(m, id, 300)
  if o.lockedBy == owner then o.lockedBy = nil end
  if ok and U.eq(m.pos, target) then
    m.reserveIdx = i
    Ctl.log("Yeni turtle #" .. m.id .. " karakol " .. o.name .. " yedeginde (park " .. k .. ")")
  else
    Ctl.log("Yeni turtle #" .. m.id .. " yedek park yerine gidemedi: " .. tostring(m.lastWhy))
  end
end

local function nextSoloRoute(o)
  local g = Ctl.growthOf(o)
  g.seq = (g.seq or 0) + 1
  local k = g.seq - 1
  local dir = (o.dir + 2 + k) % 4                 -- park sirasinin tersinden baslayip doner
  local level = math.floor(k / 4)
  local h = U.DIRS[dir]
  Ctl.dirty = true
  return { x = o.pos.x + h.x * 6, y = o.pos.y - 6 - 3 * level, z = o.pos.z + h.z * 6 }, dir
end

local function launchSolo(o, u)
  local origin, dir = nextSoloRoute(o)
  u.origin, u.heading = origin, dir
  u.cfg.length = Ctl.growthOf(o).length
  u.resumeS = nil
  u.autoStart = true
  u:setState("deploying", "Karakol buyumesi: yeni rota " .. U.key(origin) .. " " .. U.dirName(dir))
end

local function growTick()
  -- 1) yeni doganlari yedege park et
  for _, m in pairs(Ctl.members) do
    if m.bornAt and not m.unit and not m.reserveIdx and U.online(m) and m.pos then
      local o = Ctl.outposts[m.bornAt]
      if o then parkNewborn(o, m) end
    end
  end
  -- 2) karakol bazinda dagit
  for _, o in pairs(Ctl.outposts) do
    local g = o.growth
    if g and g.enabled then
      local needGroups = false
      if g.groups then
        for _, u in ipairs(attachedUnits(o)) do
          if u.kind == "group" then
            for _, slot in ipairs(Unit.MINERS) do if not u.slots[slot] then needGroups = true end end
          end
        end
      end
      if not needGroups and g.solo then
        for _, m in ipairs(reserveOf(o)) do
          local u = Ctl.newUnit(autoName(o.name .. "-solo"), "solo")
          if u then
            Ctl.assign(u, "leader", m)
            m.bornAt, m.reserveIdx = nil, nil
            u.outpost, u.grown = o.name, true
            Ctl.log("Karakol " .. o.name .. ": yeni turtle #" .. m.id .. " ile solo " .. u.name .. " kuruldu")
            launchSolo(o, u)
          end
        end
      end
      -- 3) isini bitirip park eden buyume solo'larini yeni rotaya gonder
      for _, u in pairs(Ctl.units) do
        if u.grown and u.outpost == o.name and u.state == "parked" then launchSolo(o, u) end
      end
    end
  end
end

function Ctl.growTask()
  while true do
    local ok, err = pcall(growTick)
    if not ok then Ctl.log("Buyume hatasi: " .. tostring(err)) end
    os.sleep(3)
  end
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
    if value ~= "focus" and value ~= "good" then return false, "liste: focus veya good" end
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
fill <ad>                bos turtle'lari ata
assign <ad> <slot> <id>  slot: leader L1-3 R1-3 M S1 S2
unassign <id>   del <ad>   list   units
set <ad> <anahtar> <deger>
  origin <x> <y> <z>|leader|clear  heading n|e|s|w
  grup: length spread detourMax loaderRadius ...
  suru: length layerGap maxLag
info <ad>
deploy|start|pause|recall|stop <ad>
blocks                   focus / good listeleri
block add <ad> [focus|good] [simge] [renk]
block del|move|sym|color <ad> [deger]
  (* joker: "*iron_ore", modlu: "create:zinc_ore")
outposts                 karakollari listele
grow <karakol> on|off    kendi kendine cogalma
  grow <k> groups|solo on|off, length <n>, max <n>
outpost add <ad> <x> <y> <z> [yon]  (dock; alti: bosaltma
  sandigi, ustu: yakit sandigi; yon: park sirasi)
outpost move|dir|del <ad> ...
attach <birim|suru> <karakol|none>
view [ad]                3B ASCII goruntuleyici
move <id> <x> <y> <z>    bir turtle'i elle gonder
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
  else error("outpost add|move|dir|del", 0) end
  if not ok then error(err, 0) end
  print("Tamam")
end

CMDS.grow = function(a)
  local o = Ctl.outposts[a[1] or ""]
  if not o then error("karakol yok: " .. tostring(a[1]), 0) end
  local g = Ctl.growthOf(o)
  local sub, v = a[2], a[3]
  if sub == "on" or sub == "off" then
    Ctl.setGrowth(o, sub == "on")
  elseif sub == "groups" or sub == "solo" then
    if v ~= "on" and v ~= "off" then error("grow <karakol> " .. sub .. " on|off", 0) end
    g[sub] = (v == "on")
    Ctl.dirty = true
  elseif sub == "length" then
    if not tonumber(v) then error("grow <karakol> length <n>", 0) end
    g.length = math.floor(tonumber(v))
    Ctl.dirty = true
  elseif sub == "max" or sub == "modem" then
    local ok, err = Ctl.stationCmd(o, { [sub] = v })
    if not ok then error(err, 0) end
  elseif sub == "reset" then
    local ok, err = Ctl.stationCmd(o, { resetBuilt = true })
    if not ok then error(err, 0) end
  elseif sub ~= nil then
    error("grow <karakol> [on|off | groups on|off | solo on|off | length <n> | max <n> | modem ender|wireless | reset]", 0)
  end
  local r = o.repl or {}
  print(("Cogalma: %s  gruplara: %s  solo: %s  solo rota: %d"):format(g.enabled and "ACIK" or "KAPALI",
    g.groups and "evet" or "hayir", g.solo and "evet" or "hayir", g.length))
  if o.server then
    print(("Sunucu: %s  uretilen %s/%s  modem %s"):format(tostring(r.state), tostring(r.built), tostring(r.max), tostring(r.modem)))
    local m = {}
    for k, n in pairs(r.missing or {}) do m[#m + 1] = k .. "=" .. n end
    if #m > 0 then print("Eksik: " .. table.concat(m, " ")) end
    if r.err then printError("Son hata: " .. r.err) end
  else
    print("Bu karakolun sunucusu yok; uretim icin station.lua gerekli.")
  end
  local res = reserveOf(o)
  if #res > 0 then print("Yedekte bekleyen yeni turtle: " .. #res) end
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
  for _, list in ipairs({ "focus", "good" }) do
    term.setTextColor(colors.yellow)
    print(list == "focus" and "FOCUS (aranir, asla atilmaz):" or "GOOD TO HAVE (tutulur, envanter dolunca atilir):")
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
    if not name then error("block add <ad> [focus|good] [simge] [renk]", 0) end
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
net.open()
rednet.host(cfg.protocol, cfg.controllerHost)
net.broadcast({ t = "hello_req" })

Sched.spawn(receiverTask, "net")
Sched.spawn(saverTask, "save")
Sched.spawn(function() Panel.run(Ctl) end, "panel")
Sched.spawn(shellTask, "shell")
Sched.spawn(Ctl.growTask, "grow")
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
