-- Izleyici sunucusu (kontrolcuda calisir): cep bilgisayari (pocket) uygulamasina SADECE OKUMA
-- amacli bilgi verir.
--
-- * Ayri bir protokol kullanir (cfg.viewProtocol = "hivemind_view"); turtle'larin konustugu
--   "hivemind" protokolune hic dokunmaz.
-- * Gelen istekler yalnizca sorgudur: durum ozeti ve harita verisi. Burada hicbir komut,
--   ayar degisikligi ya da turtle'a mesaj yoktur; cevap sadece soran bilgisayara gider.
--
-- Istekler:
--   { t = "v_hello" }                                   -> { t = "v_hello", id, ver }
--   { t = "v_status", rid }                             -> { t = "v_status", rid, teams, turtles, alerts, outposts }
--   { t = "v_index", rid, since, styles }               -> { t = "v_index", rid, list = {{k, s}...}, now, styles }
--   { t = "v_chunk", rid, cx, cz, since }               -> { t = "v_chunk", rid, k, stamp, pal, layers = {[y] = kodlu} }
local U = require("lib.util")
local cfg = require("lib.config")
local Map = require("lib.map")
local Blocks = require("lib.blocks")
local Watch = require("lib.watch")

local V = { VER = 2 }

local SLOT_CHAR = { leader = "@", L1 = "<", L2 = "<", L3 = "<", R1 = ">", R2 = ">", R3 = ">", M = "M", S1 = "s", S2 = "s" }

---------------------------------------------------------------- durum ozeti
local function fuelCap(m)
  return (m.kind == "loader") and (cfg.outpostLoaderFuel or 5000) or (cfg.outpostMinerFuel or 5000)
end

local function unitProg(u)
  local s = u.s or 0
  if u.state == "parked" or u.state == "recalling" then s = math.max(s, u.resumeS or 0) end
  return math.min(1, s / math.max(1, (u.laneLen or u.cfg.length) or 1))
end

local function worstAlert(name)
  local top
  for _, a in ipairs(Watch.visible(name, 2)) do
    if not top or Watch.SEV[a.sev] > Watch.SEV[top] then top = a.sev end
  end
  return top
end

local function teamOf(ctl, e)
  local now = U.now()
  local isSwarm = ctl.isSwarm(e)
  local units = isSwarm and e:groupList() or { e }
  local t = {
    name = e.name, kind = isSwarm and "swarm" or e.kind, state = e.state, msg = e.msg,
    returnWhy = e.returnWhy, outpost = e.outpost, parent = e.parent, auto = ctl.autoOn(e) and true or false,
    alert = worstAlert(e.name), groups = {}, members = {}, on = 0, tot = 0,
    stateAge = e.stateAt and (now - e.stateAt) or nil,
  }
  local prog
  for _, u in ipairs(units) do
    local a, b = u:onlineCount()
    t.on, t.tot = t.on + a, t.tot + b
    for _, s in ipairs(u:slotList()) do
      local m = u:member(s)
      if m then
        t.members[#t.members + 1] = { id = m.id, slot = s, group = isSwarm and u.name or nil }
        if U.online(m) and type(m.fuel) == "number" then t.minFuel = math.min(t.minFuel or m.fuel, m.fuel) end
      end
    end
    local p = unitProg(u)
    prog = math.min(prog or p, p)
    if isSwarm then t.groups[#t.groups + 1] = u.name end
  end
  t.prog = prog or 0
  local I = ctl.autoInfo(e)
  if I and I.y then
    t.autoY, t.autoDir, t.autoIdx, t.routes, t.autoLeg = I.y, I.dirName, I.dirIdx, I.routes, I.leg
    t.autoN = I.lanes   -- kare desen: serit sayisi (autoIdx = serit)
  end
  local T = e.trip
  if T and T.start and not e.parent then
    local mined = 0
    for id, sn in pairs(T.snap or {}) do
      local m = ctl.members[id]
      if m and m.acc then mined = mined + math.max(0, (m.acc.mined or 0) - ((sn.a or {}).mined or 0)) end
    end
    t.tripAge, t.tripMined = now - T.start, mined
  end
  return t
end

local function turtleOf(ctl, m)
  local now = U.now()
  local u = m.unit and ctl.units[m.unit]
  local a = m.acc or {}
  return {
    id = m.id, label = m.label, kind = m.kind, unit = m.unit, slot = m.slot,
    top = u and (u.parent or u.name) or nil,
    char = m.slot and SLOT_CHAR[m.slot] or "?",
    pos = U.copyPos(m.pos), dir = m.dir, fuel = m.fuel, fuelCap = fuelCap(m), fuelItems = m.fuelItems,
    free = m.free, full = m.full, state = m.state, online = U.online(m),
    seenAgo = m.lastSeen and (now - m.lastSeen) or nil,
    busy = u and u.busy[m.slot or ""] and true or false,
    op = m.pending and m.cmdOp or nil, opAge = m.pending and m.cmdAt and (now - m.cmdAt) or nil,
    lastOk = m.lastOk, lastWhy = m.lastWhy and tostring(m.lastWhy) or nil,
    failStreak = m.failStreak, failWhy = m.failWhy and tostring(m.failWhy) or nil,
    movedAgo = m.movedAt and (now - m.movedAt) or nil, ver = m.ver,
    acc = { mined = a.mined, ores = a.ores, veins = a.veins, fed = a.fed, dist = a.dist, dep = a.dep },
  }
end

function V.status(ctl)
  local r = { teams = {}, turtles = {}, alerts = {}, outposts = {}, time = os.date and os.date("%H:%M") or "" }
  local names = {}
  for n in pairs(ctl.swarms) do names[#names + 1] = n end
  for n in pairs(ctl.units) do names[#names + 1] = n end
  table.sort(names)
  for _, n in ipairs(names) do
    local e = ctl.entity(n)
    if e then r.teams[#r.teams + 1] = teamOf(ctl, e) end
  end
  local ids = {}
  for id in pairs(ctl.members) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do r.turtles[#r.turtles + 1] = turtleOf(ctl, ctl.members[id]) end
  local now = U.now()
  for _, a in ipairs(Watch.list or {}) do
    r.alerts[#r.alerts + 1] = { key = a.key, sev = a.sev, text = a.text, hint = a.hint, ent = a.ent, mid = a.mid,
      pos = U.copyPos(a.pos), age = a.since and (now - a.since) or 0, acked = Watch.acked[a.key] and true or false }
  end
  for n, o in pairs(ctl.outposts) do
    r.outposts[#r.outposts + 1] = { name = n, pos = U.copyPos(o.pos), dir = o.dir, server = o.server,
      online = o.server and o.lastSeen and (now - o.lastSeen) < 30 or nil,
      warn = o.status and o.status.warn, points = o.points }
  end
  table.sort(r.outposts, function(a, b) return a.name < b.name end)
  return r
end

---------------------------------------------------------------- harita esitleme
-- Cep bilgisayari haritanin kendi kopyasini tutar. Once hangi chunk'larin degistigini sorar
-- (v_index), sonra degisen chunk'larin sadece degisen katmanlarini indirir (v_chunk).
--
-- Katman kodlamasi (V.encode): 256 hucre (li = (z%16)*16 + x%16), deger 0 = bilinmiyor, digerleri
-- palet numarasi. Ardisik ayni degerler tek parca: [adet][deger_yuksek][deger_dusuk], hepsi 33..126
-- arasi yazilabilir karakter (adet 1..94, deger 0..8835).
local B0, BASE = 33, 94

function V.encode(vals)
  local out = {}
  local i = 0
  while i < 256 do
    local v = vals[i] or 0
    local n = 1
    while i + n < 256 and n < BASE and (vals[i + n] or 0) == v do n = n + 1 end
    if v >= BASE * BASE then v = 0 end
    out[#out + 1] = string.char(B0 + n - 1, B0 + math.floor(v / BASE), B0 + v % BASE)
    i = i + n
  end
  return table.concat(out)
end

-- Blok listelerinden gelen gorunumler (simge, renk) - paletteki her ad icin
local function styles()
  local r = {}
  for _, name in ipairs(Map.pal) do
    local e = Blocks.find(name)
    if e then r[name] = { sym = e.sym, color = e.color, list = e.list } end
  end
  return r
end

function V.index(q)
  local since = tonumber(q.since) or 0
  local r = { list = Map.changedSince(since), now = os.epoch("utc") }
  if q.styles then r.styles = styles() end
  return r
end

function V.chunk(q)
  local cx, cz = math.floor(tonumber(q.cx) or 0), math.floor(tonumber(q.cz) or 0)
  local layers, stamp = Map.layers(cx, cz, tonumber(q.since) or 0)
  local r = { cx = cx, cz = cz, k = cx .. "_" .. cz, stamp = stamp, layers = {}, pal = {} }
  for y, L in pairs(layers) do
    for _, id in pairs(L) do r.pal[id] = Map.pal[id] end
    r.layers[y] = V.encode(L)
  end
  return r
end

---------------------------------------------------------------- istek isleyici
function V.handle(ctl, id, msg)
  if type(msg) ~= "table" then return end
  local r
  if msg.t == "v_hello" then
    r = { t = "v_hello", id = os.getComputerID(), ver = V.VER }
  elseif msg.t == "v_status" then
    r = V.status(ctl)
    r.t = "v_status"
  elseif msg.t == "v_index" then
    r = V.index(msg)
    r.t = "v_index"
  elseif msg.t == "v_chunk" then
    r = V.chunk(msg)
    r.t = "v_chunk"
  else
    return
  end
  r.rid = msg.rid
  rednet.send(id, r, cfg.viewProtocol)
end

-- Gorev: sadece izleyici protokolundeki mesajlari dinler
function V.task(ctl)
  while true do
    local id, msg = rednet.receive(cfg.viewProtocol)
    local ok, err = pcall(V.handle, ctl, id, msg)
    if not ok then ctl.log("Izleyici hatasi: " .. tostring(err)) end
  end
end

return V
