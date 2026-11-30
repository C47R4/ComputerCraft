-- Aerofleet ana sunucu.
--   * Araclari kaydeder ve durumlarini izler (cevrimici/disi, konum, kargo, yakit, is)
--   * Duraklari ve rotalari tutar
--   * Is kuyrugunu yonetir: isi belirli araca ya da gerekli yetenegi olan en yakin bos araca verir
--   * Terminal komutlari + (varsa) monitorde canli tablo
local U = require("lib.util")
local cfg = require("lib.config")
local net = require("lib.net")
local Jobs = require("jobs")
local Route = require("jobs.route")

local DB = cfg.saveDir .. "/server.db"
local S = { stops = {}, routes = {}, vehicles = {}, jobs = {}, nextJob = 1 }
local logs = {}

local function save()
  U.saveFile(DB, { stops = S.stops, routes = S.routes, vehicles = S.vehicles, jobs = S.jobs, nextJob = S.nextJob })
end

local function load()
  local d = U.loadFile(DB)
  if type(d) == "table" then
    for k, v in pairs(d) do S[k] = v end
  end
  for _, v in pairs(S.vehicles) do v.lastSeen = 0 end
end

local function log(msg, quiet)
  local line = textutils.formatTime(os.time(), true) .. " " .. msg
  logs[#logs + 1] = line
  if #logs > 200 then table.remove(logs, 1) end
  if not quiet then print(line) end
end

local function online(v) return v.lastSeen and (U.now() - v.lastSeen) <= cfg.offlineAfter end

local function hasCap(v, cap)
  if not cap then return true end
  for _, c in ipairs(v.caps or {}) do if c == cap then return true end end
  return false
end

local function stopData(name)
  local st = name and S.stops[name]
  if not st then return nil end
  return { x = st.x, y = st.y, z = st.z, heading = st.heading, name = name, actions = st.actions }
end

local function sendSet(v)
  if v.id then net.send(v.id, { t = "set", home = stopData(v.home), refuel = stopData(v.refuel) }) end
end

local function sendSetAll() for _, v in pairs(S.vehicles) do sendSet(v) end end

---------------------------------------------------------------- isler
local function jobById(id)
  for _, j in ipairs(S.jobs) do if j.id == id then return j end end
end

local function finished(j) return j.status == "done" or j.status == "failed" or j.status == "cancelled" end

local function trimJobs()
  local keep, old = {}, {}
  for _, j in ipairs(S.jobs) do if finished(j) then old[#old + 1] = j else keep[#keep + 1] = j end end
  for i = math.max(1, #old - 30), #old do keep[#keep + 1] = old[i] end
  table.sort(keep, function(a, b) return a.id < b.id end)
  S.jobs = keep
end

local function jobTarget(j)
  local p = j.params or {}
  if p.target then return p.target end
  if p.legs and p.legs[1] then return p.legs[1].target end
  if p.x1 then return { x = (p.x1 + p.x2) / 2, y = p.topY, z = (p.z1 + p.z2) / 2 } end
end

local function send(v, j)
  j.status, j.vehicle, j.sentAt = "sent", v.name, U.now()
  v.job = j.id
  net.send(v.id, { t = "job", job = { id = j.id, type = j.type, params = j.params },
    home = stopData(v.home) or false, refuel = stopData(v.refuel) or false })
  log(string.format("#%d %s -> %s", j.id, j.type, v.name))
end

local function dispatch()
  local changed = false
  for _, j in ipairs(S.jobs) do
    if j.status == "sent" and U.now() - j.sentAt > 15 then
      local v = S.vehicles[j.vehicle]
      log("#" .. j.id .. " onaylanmadi, tekrar kuyrukta")
      j.status = "queued"
      if v and v.job == j.id then v.job = nil end
      if not j.fixed then j.vehicle = nil end
      changed = true
    end
    if j.status == "queued" then
      local best, bestD
      local tgt = jobTarget(j)
      for _, v in pairs(S.vehicles) do
        if online(v) and not v.job and (not j.vehicle or j.vehicle == v.name) and hasCap(v, j.needs) then
          local d = (tgt and v.status and v.status.pos) and U.dist(v.status.pos, tgt) or 1e9
          if not best or d < bestD then best, bestD = v, d end
        end
      end
      if best then send(best, j); changed = true end
    end
  end
  if changed then save() end
end

local function newJob(type, params, target, needs)
  local j = { id = S.nextJob, type = type, params = params, status = "queued", created = U.now(), needs = needs }
  S.nextJob = S.nextJob + 1
  if target then j.vehicle = target; j.fixed = true end
  S.jobs[#S.jobs + 1] = j
  trimJobs()
  save()
  dispatch()
  return j
end

local function cancelJob(j, reason)
  if finished(j) then return end
  if j.status == "queued" then
    j.status = "cancelled"; j.msg = reason
  else
    local v = S.vehicles[j.vehicle]
    if v and v.id then net.send(v.id, { t = "cancel", id = j.id, reason = reason }) end
    j.cancelling = true
  end
  save()
end

-- Araci hemen eve gonder (mevcut isi keser)
local function recall(v)
  if not v.home or not S.stops[v.home] then return false, v.name .. ": ev duragi yok (set " .. v.name .. " home <durak>)" end
  if v.job then
    local j = jobById(v.job)
    if j then j.cancelling = true end
  end
  for _, j in ipairs(S.jobs) do
    if j.status == "queued" and j.vehicle == v.name then j.status = "cancelled"; j.msg = "geri cagrildi" end
  end
  local j = { id = S.nextJob, type = "home", params = { target = stopData(v.home) }, status = "queued", created = U.now(), vehicle = v.name, fixed = true }
  S.nextJob = S.nextJob + 1
  S.jobs[#S.jobs + 1] = j
  if online(v) then send(v, j) end
  save()
  return true
end

---------------------------------------------------------------- ag
local function onMessage(id, msg)
  local name = msg.name
  if type(name) ~= "string" then return end
  local v = S.vehicles[name]
  if msg.t == "status" then
    if not v then
      v = { name = name }
      S.vehicles[name] = v
      log("yeni arac: " .. name .. " (" .. tostring(msg.kind) .. ")")
    end
    local wasOnline = online(v)
    v.id, v.kind, v.caps, v.status, v.lastSeen = id, msg.kind, msg.caps, msg, U.now()
    if v.home == nil and msg.home then v.home = msg.home end
    if v.refuel == nil and msg.refuelStop then v.refuel = msg.refuelStop end
    if not wasOnline then
      net.send(id, { t = "welcome", home = stopData(v.home), refuel = stopData(v.refuel) })
      if wasOnline == false and v.lastSeen then log(name .. " cevrimici", true) end
    end
    local mj = msg.job and jobById(msg.job)
    if mj and not finished(mj) then
      v.job = mj.id
      if mj.status == "sent" then mj.status = "running" end
    elseif not msg.job and v.job then
      local j = jobById(v.job)
      if not j or j.status ~= "sent" then v.job = nil end
    end
  elseif not v then return
  elseif msg.t == "job_ack" then
    local j = jobById(msg.id)
    if j then j.status = "running"; j.started = U.now(); v.job = j.id; save() end
  elseif msg.t == "job_done" then
    local j = jobById(msg.id)
    if j then
      j.status, j.msg, j.ended = msg.result, msg.msg, U.now()
      log(string.format("#%d %s %s: %s%s", j.id, j.type, name, msg.result, msg.msg and (" - " .. msg.msg) or ""))
    end
    if v.job == msg.id then v.job = nil end
    save()
    dispatch()
  elseif msg.t == "log" then
    log("[" .. name .. "] " .. tostring(msg.msg), true)
  end
end

local function netLoop()
  while true do
    local id, msg = net.receive(1)
    if id and type(msg) == "table" then onMessage(id, msg) end
  end
end

local function dispatchLoop()
  local n = 0
  while true do
    os.sleep(1)
    n = n + 1
    dispatch()
    if n % 10 == 0 then net.broadcast({ t = "server" }) end
  end
end

---------------------------------------------------------------- yardimcilar (is modulleri icin)
local H = { stops = S.stops, routes = S.routes }
-- args[i] ya durak adi ya da x y z. Doner: konum, sonraki indeks  (hata: nil, mesaj)
function H.point(args, i)
  i = i or 1
  if tonumber(args[i]) then
    local x, y, z = tonumber(args[i]), tonumber(args[i + 1]), tonumber(args[i + 2])
    if not (x and y and z) then return nil, "koordinat eksik (x y z)" end
    return { x = x + 0.5, y = y, z = z + 0.5 }, i + 3
  end
  local st = stopData(args[i])
  if not st then return nil, "durak yok: " .. tostring(args[i]) end
  return st, i + 1
end

---------------------------------------------------------------- terminal
local function pct(v) return v and (math.floor(v * 100 + 0.5) .. "%") or "-" end

local function vehicleLine(v)
  local st = v.status or {}
  local lv = st.levels or {}
  return string.format("%s %s %s %s c:%s f:%s %s", U.pad(v.name, 10), U.pad(v.kind or "?", 6),
    online(v) and "ON " or "OFF", U.pad(v.job and ("#" .. v.job) or "-", 5), U.pad(pct(lv.cargo), 4), U.pad(pct(lv.fuel), 4),
    tostring(st.text or ""))
end

local HELP = {
  "list | info <arac>             araclar",
  "set <arac> home|refuel <durak> ev / yakit duragi",
  "stops | stop add <ad> <x> <y> <z> [yon]",
  "stop here <ad> <arac> [yon]    aracin konumunu durak yap",
  "stop act <ad> <eylemler>       durak varsayilan eylemleri",
  "stop del <ad>",
  "routes | route new <ad> [loop|once] | route show <ad>",
  "route add <rota> <durak> [eylem, eylem...]",
  "route del <rota> [sira]        rota ya da bir durak",
  "run <arac|@yetenek|@> <is> ... is ver (jobs: isler)",
  "jobs | cancel <id> | recall <arac|all> | estop",
  "log",
}

local function cmd(line)
  local a = U.split(line)
  local c = a[1]
  if not c then return end
  if c == "help" then for _, l in ipairs(HELP) do print(l) end
  elseif c == "list" then
    local names = {}
    for n in pairs(S.vehicles) do names[#names + 1] = n end
    table.sort(names)
    for _, n in ipairs(names) do print(vehicleLine(S.vehicles[n])) end
    if #names == 0 then print("kayitli arac yok") end
  elseif c == "info" then
    local v = S.vehicles[a[2] or ""]
    if not v then print("arac yok"); return end
    local st = v.status or {}
    print(vehicleLine(v))
    print("yetenek: " .. table.concat(v.caps or {}, ","))
    print("konum: " .. U.fmtPos(st.pos) .. " yon: " .. tostring(st.heading) .. " hiz: " .. tostring(st.speed))
    print("ev: " .. tostring(v.home) .. " yakit: " .. tostring(v.refuel))
    for k, lv in pairs(st.levels or {}) do print("  " .. k .. ": " .. pct(lv)) end
    if st.err then print("hata: " .. st.err) end
  elseif c == "set" then
    local v = S.vehicles[a[2] or ""]
    if not v or (a[3] ~= "home" and a[3] ~= "refuel") then print("set <arac> home|refuel <durak>"); return end
    if a[4] and not S.stops[a[4]] then print("durak yok"); return end
    v[a[3]] = a[4]
    save(); sendSet(v); print("tamam")
  elseif c == "stops" then
    local names = {}
    for n in pairs(S.stops) do names[#names + 1] = n end
    table.sort(names)
    for _, n in ipairs(names) do
      local s = S.stops[n]
      local acts = {}
      for _, x in ipairs(s.actions or {}) do acts[#acts + 1] = Route.describeAction(x) end
      print(string.format("%s %d %d %d %s %s", U.pad(n, 12), s.x, s.y, s.z, s.heading and ("yon " .. s.heading) or "",
        table.concat(acts, ", ")))
    end
  elseif c == "stop" then
    local sub, name = a[2], a[3]
    if sub == "add" and tonumber(a[6]) then
      S.stops[name] = { x = tonumber(a[4]), y = tonumber(a[5]), z = tonumber(a[6]), heading = tonumber(a[7]) }
      save(); sendSetAll(); print("durak eklendi: " .. name)
    elseif sub == "here" and a[4] then
      local v = S.vehicles[a[4]]
      if not v or not v.status or not v.status.pos then print("arac/konum yok"); return end
      local p = v.status.pos
      S.stops[name] = { x = math.floor(p.x), y = math.floor(p.y + 0.5), z = math.floor(p.z),
        heading = tonumber(a[5]) or v.status.heading }
      save(); sendSetAll(); print("durak eklendi: " .. name .. " " .. U.fmtPos(S.stops[name]))
    elseif sub == "act" and S.stops[name or ""] then
      local acts, err = Route.parseActions({ table.unpack(a, 4) })
      if not acts then print(err); return end
      S.stops[name].actions = acts
      save(); sendSetAll(); print("tamam")
    elseif sub == "del" and S.stops[name or ""] then
      S.stops[name] = nil; save(); sendSetAll(); print("silindi")
    else print("stop add|here|act|del ...") end
  elseif c == "routes" then
    for n, r in pairs(S.routes) do
      local names = {}
      for _, l in ipairs(r.legs) do names[#names + 1] = l.stop end
      print(U.pad(n, 12) .. (r.loop and "[dongu] " or "[tek] ") .. table.concat(names, " > "))
    end
  elseif c == "route" then
    local sub, name = a[2], a[3]
    if sub == "new" and name then
      S.routes[name] = { loop = a[4] ~= "once", legs = {} }
      save(); print("rota olusturuldu: " .. name)
    elseif sub == "add" and S.routes[name or ""] then
      if not S.stops[a[4] or ""] then print("durak yok: " .. tostring(a[4])); return end
      local acts, err = Route.parseActions({ table.unpack(a, 5) })
      if not acts then print(err); return end
      table.insert(S.routes[name].legs, { stop = a[4], actions = acts })
      save(); print("eklendi (" .. #S.routes[name].legs .. ")")
    elseif sub == "show" and S.routes[name or ""] then
      local r = S.routes[name]
      print(name .. (r.loop and " (dongu)" or " (tek)"))
      for i, l in ipairs(r.legs) do
        local acts = {}
        for _, x in ipairs(l.actions) do acts[#acts + 1] = Route.describeAction(x) end
        print(string.format(" %d. %s  %s", i, l.stop, table.concat(acts, ", ")))
      end
    elseif sub == "del" and S.routes[name or ""] then
      if tonumber(a[4]) then table.remove(S.routes[name].legs, tonumber(a[4])) else S.routes[name] = nil end
      save(); print("silindi")
    else print("route new|add|show|del ...") end
  elseif c == "run" then
    local tgt, jt = a[2], a[3]
    local mod = Jobs.get(jt or "")
    if not tgt or not mod or mod.internal then
      print("run <arac|@yetenek|@> <is> ...  isler:")
      for _, n in ipairs(Jobs.names()) do
        local m = Jobs.get(n)
        if m and not m.internal then print("  " .. m.help) end
      end
      return
    end
    local vehicle, needs = nil, mod.needs
    if tgt:sub(1, 1) == "@" then
      if #tgt > 1 then needs = tgt:sub(2) end
    else
      local v = S.vehicles[tgt]
      if not v then print("arac yok: " .. tgt); return end
      if mod.needs and not hasCap(v, mod.needs) then print(tgt .. " araci '" .. mod.needs .. "' yetenegine sahip degil"); return end
      vehicle, needs = tgt, nil
    end
    local params, err = mod.parse({ table.unpack(a, 4) }, H)
    if not params then print(err or "hatali arguman"); return end
    local j = newJob(jt, params, vehicle, needs)
    print("is #" .. j.id .. " " .. j.status .. (j.vehicle and (" -> " .. j.vehicle) or ""))
  elseif c == "jobs" then
    for _, j in ipairs(S.jobs) do
      print(string.format("#%-3d %-7s %-9s %-10s %s", j.id, j.type, j.status, j.vehicle or (j.needs and ("@" .. j.needs)) or "@",
        j.msg or ""))
    end
  elseif c == "cancel" and tonumber(a[2]) then
    local j = jobById(tonumber(a[2]))
    if j then cancelJob(j, "sunucudan iptal"); print("iptal istendi") else print("is yok") end
  elseif c == "recall" and a[2] then
    local list = {}
    if a[2] == "all" then for _, v in pairs(S.vehicles) do list[#list + 1] = v end
    elseif S.vehicles[a[2]] then list[1] = S.vehicles[a[2]] end
    for _, v in ipairs(list) do
      local ok, e = recall(v)
      print(ok and (v.name .. " eve donuyor") or e)
    end
  elseif c == "estop" then
    for _, j in ipairs(S.jobs) do
      if j.status == "queued" then j.status = "cancelled"; j.msg = "acil durdurma" end
    end
    for _, v in pairs(S.vehicles) do if v.id then net.send(v.id, { t = "estop" }) end end
    save(); print("TUM ARACLAR DURDURULDU (konumlarini koruyorlar)")
  elseif c == "log" then
    for i = math.max(1, #logs - 15), #logs do print(logs[i]) end
  else print("bilinmeyen komut, 'help'") end
end

local function shellLoop()
  print("Aerofleet ana sunucu (#" .. os.getComputerID() .. ")  'help' yazin")
  local history = {}
  while true do
    write("aero> ")
    local line = read(nil, history)
    if line and line ~= "" then
      history[#history + 1] = line
      local ok, err = pcall(cmd, line)
      if not ok then print("hata: " .. tostring(err)) end
    end
  end
end

---------------------------------------------------------------- monitor
local function monitorLoop()
  while true do
    local mon = peripheral.find("monitor")
    if mon then
      mon.setTextScale(0.5)
      mon.setBackgroundColor(colors.black)
      mon.clear()
      local w = mon.getSize()
      mon.setCursorPos(1, 1)
      mon.setTextColor(colors.yellow)
      mon.write("AEROFLEET  " .. textutils.formatTime(os.time(), true))
      local names = {}
      for n in pairs(S.vehicles) do names[#names + 1] = n end
      table.sort(names)
      local y = 3
      for _, n in ipairs(names) do
        local v = S.vehicles[n]
        mon.setCursorPos(1, y)
        mon.setTextColor(online(v) and (v.job and colors.lime or colors.white) or colors.gray)
        mon.write(vehicleLine(v):sub(1, w))
        local st = v.status or {}
        mon.setCursorPos(3, y + 1)
        mon.setTextColor(colors.lightGray)
        mon.write(("konum " .. U.fmtPos(st.pos) .. (st.err and ("  ! " .. st.err) or "")):sub(1, w - 2))
        y = y + 2
      end
      y = y + 1
      local q = 0
      for _, j in ipairs(S.jobs) do if j.status == "queued" then q = q + 1 end end
      mon.setCursorPos(1, y); mon.setTextColor(colors.yellow); mon.write("Kuyruk: " .. q)
      local _, h = mon.getSize()
      for i = math.max(1, #logs - (h - y - 1) + 1), #logs do
        y = y + 1
        if y > h then break end
        mon.setCursorPos(1, y); mon.setTextColor(colors.lightGray); mon.write(logs[i]:sub(1, w))
      end
    end
    os.sleep(1)
  end
end

---------------------------------------------------------------- basla
load()
H.stops, H.routes = S.stops, S.routes
net.open()
net.host(cfg.serverHost)
net.broadcast({ t = "server" })
parallel.waitForAny(netLoop, dispatchLoop, shellLoop, monitorLoop)
