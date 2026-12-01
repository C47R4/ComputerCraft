-- Izleyici sunucusu (kontrolcuda calisir): cep bilgisayari (pocket) uygulamasina SADECE OKUMA
-- amacli bilgi verir.
--
-- * Ayri bir protokol kullanir (cfg.viewProtocol = "hivemind_view"); turtle'larin konustugu
--   "hivemind" protokolune hic dokunmaz.
-- * Gelen istekler yalnizca sorgudur: durum ozeti ve harita kesiti. Burada hicbir komut,
--   ayar degisikligi ya da turtle'a mesaj yoktur; cevap sadece soran bilgisayara gider.
--
-- Istekler:
--   { t = "v_hello" }                                   -> { t = "v_hello", id, ver }
--   { t = "v_status", rid }                             -> { t = "v_status", rid, teams, turtles, alerts, outposts }
--   { t = "v_map", rid, cx, cz, y, w, h, s }            -> { t = "v_map", rid, x0, z0, y, w, h, s, rows = {{t,f,b}...} }
local U = require("lib.util")
local cfg = require("lib.config")
local Map = require("lib.map")
local Blocks = require("lib.blocks")
local Watch = require("lib.watch")

local V = { VER = 1 }

local SLOT_CHAR = { leader = "@", L1 = "<", L2 = "<", L3 = "<", R1 = ">", R2 = ">", R3 = ">", M = "M", S1 = "s", S2 = "s" }
local DARK = {
  [colors.brown] = true, [colors.blue] = true, [colors.purple] = true, [colors.red] = true,
  [colors.black] = true, [colors.gray] = true, [colors.green] = true, [colors.magenta] = true,
}
local function hex(c) return string.format("%x", math.floor(math.log(c) / math.log(2) + 0.5)) end
local function fgFor(bg) return DARK[bg] and colors.white or colors.black end

---------------------------------------------------------------- durum ozeti
local function fuelCap(m)
  return (m.kind == "loader") and (cfg.outpostLoaderFuel or 5000) or (cfg.outpostMinerFuel or 5000)
end

local function unitProg(u)
  local s = u.s or 0
  if u.state == "parked" or u.state == "recalling" then s = math.max(s, u.resumeS or 0) end
  return math.min(1, s / math.max(1, u.cfg.length or 1))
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
  if I and I.y then t.autoY, t.autoDir, t.autoIdx, t.routes = I.y, I.dirName, I.dirIdx, I.routes end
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

---------------------------------------------------------------- harita kesiti
-- Hucre onemi (yaklastirma kapaliyken s*s blogun en onemlisi gosterilir)
local function cellStyle(name)
  if not name then return 0, " ", colors.black, colors.black end
  if U.PASSABLE[name] then
    if name == "water" then return 2, "~", colors.lightBlue, colors.blue end
    if name == "lava" then return 3, "~", colors.yellow, colors.orange end
    return 2, " ", colors.gray, colors.gray
  end
  local e = Blocks.find(name)
  if e then return e.list == "focus" and 5 or 4, e.sym, fgFor(e.color), e.color end
  if name:find("bedrock") then return 1, "#", colors.gray, colors.black end
  return 1, " ", colors.lightGray, colors.lightGray
end

local MAX_CELLS = 64 * 48

function V.map(ctl, q)
  local w = U.clamp(math.floor(tonumber(q.w) or 26), 1, 64)
  local h = U.clamp(math.floor(tonumber(q.h) or 16), 1, 48)
  if w * h > MAX_CELLS then h = math.floor(MAX_CELLS / w) end
  local s = U.clamp(math.floor(tonumber(q.s) or 1), 1, 8)
  local y = math.floor(tonumber(q.y) or 64)
  local cx, cz = math.floor(tonumber(q.cx) or 0), math.floor(tonumber(q.cz) or 0)
  local x0 = cx - math.floor(w / 2) * s
  local z0 = cz - math.floor(h / 2) * s

  -- ust katman: turtle'lar, karakollar
  local function cellOf(x, z)
    local col, row = math.floor((x - x0) / s), math.floor((z - z0) / s)
    if col < 0 or col >= w or row < 0 or row >= h then return nil end
    return row * w + col
  end
  local occ = {}
  local function put(x, z, ch, fg, prio)
    local k = cellOf(x, z)
    if k and (not occ[k] or occ[k].p < prio) then occ[k] = { c = ch, fg = fg, p = prio } end
  end
  for _, o in pairs(ctl.outposts) do
    if o.pos and math.abs(o.pos.y - y) <= 1 then put(o.pos.x, o.pos.z, "K", colors.orange, 2) end
    for _, p in ipairs(o.points or {}) do
      if p.pos and p.pos.y == y then put(p.pos.x, p.pos.z, p.type == "fuel" and "Y" or "B", colors.orange, 1) end
    end
  end
  for _, m in pairs(ctl.members) do
    if m.pos then
      local dy = m.pos.y - y
      local u = m.unit and ctl.units[m.unit]
      local ch = m.slot and SLOT_CHAR[m.slot] or "?"
      if dy == 0 then
        local fg = U.online(m) and colors.white or colors.red
        if U.online(m) and u and u.busy[m.slot or ""] then fg = colors.yellow end
        put(m.pos.x, m.pos.z, ch, fg, 10)
      elseif math.abs(dy) <= 3 then
        -- baska kattaki turtle: soluk gosterilir (ustteyse ^, alttaysa v yerine kendi harfi, gri)
        put(m.pos.x, m.pos.z, ch, U.online(m) and colors.lightGray or colors.red, 5)
      end
    end
  end

  local rows = {}
  for row = 0, h - 1 do
    local t, f, b = {}, {}, {}
    for col = 0, w - 1 do
      local bx, bz = x0 + col * s, z0 + row * s
      local best, ch, fg, bg = -1, " ", colors.black, colors.black
      for dz = 0, s - 1 do
        for dx = 0, s - 1 do
          local p, c2, f2, b2 = cellStyle(Map.get(bx + dx, y, bz + dz))
          if p > best then best, ch, fg, bg = p, c2, f2, b2 end
        end
      end
      local o = occ[row * w + col]
      if o then
        ch, fg = o.c, o.fg
        if bg == colors.gray or bg == fg then bg = colors.black end
      end
      t[#t + 1], f[#f + 1], b[#b + 1] = ch, hex(fg), hex(bg)
    end
    rows[#rows + 1] = { table.concat(t), table.concat(f), table.concat(b) }
  end
  return { x0 = x0, z0 = z0, y = y, w = w, h = h, s = s, rows = rows }
end

-- Tek bir blogun adi (haritada dokunulan hucre icin)
function V.cell(ctl, q)
  local x, y, z = tonumber(q.x), tonumber(q.y), tonumber(q.z)
  if not (x and y and z) then return nil end
  return Map.get(math.floor(x), math.floor(y), math.floor(z))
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
  elseif msg.t == "v_map" then
    r = V.map(ctl, msg)
    r.t = "v_map"
  elseif msg.t == "v_cell" then
    r = { t = "v_cell", x = msg.x, y = msg.y, z = msg.z, name = V.cell(ctl, msg) }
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
