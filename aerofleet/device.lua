-- Aerofleet arac (cihaz) yonetim sunucusu.
-- Create Aeronautics aracinin uzerindeki bilgisayarda calisir:
--   * Ana sunucuya durumunu bildirir (konum, yon, kargo, yakit, is)
--   * Sunucudan gelen isleri (rota, kazi, konuma gitme, ...) jobs/ modulleriyle yurutur
--   * Is ilerlemesini diske yazar; yeniden baslatilinca kaldigi yerden devam eder
--   * Bos kaldiginda konumunu korur (askida bekler)
-- Ayarlar: /aerofleet/vehicle.lua (presets/ klasorundeki orneklere bakin)
local U = require("lib.util")
local cfg = require("lib.config")
local net = require("lib.net")
local Driver = require("lib.driver")
local Sensors = require("lib.sensors")
local Flight = require("lib.flight")
local Jobs = require("jobs")

local VFILE = "/aerofleet/vehicle.lua"
if not fs.exists(VFILE) then
  error("Arac ayari yok: " .. VFILE .. "\nOrnek: cp /aerofleet/presets/cargo.lua " .. VFILE, 0)
end
local V = dofile(VFILE)
V.caps = V.caps or {}
local fcfg = U.deepcopy(cfg.flight)
if V.flight then cfg.merge(fcfg, V.flight) end

local drv = Driver.new(V)
local sens = Sensors.new(V)
local F = Flight.new(drv, fcfg, cfg.tick)

local JOB_FILE = cfg.saveDir .. "/job.db"
local R = {
  server = nil, job = nil, nextJob = nil, cancel = false, cancelReason = nil,
  text = "basliyor", err = nil, anchor = nil, manual = false,
  home = nil, refuel = nil, logs = {},
}

local function log(msg)
  local line = os.date and textutils.formatTime(os.time(), true) .. " " .. msg or msg
  print(line)
  R.logs[#R.logs + 1] = msg
  if #R.logs > 50 then table.remove(R.logs, 1) end
  if R.server then net.send(R.server, { t = "log", name = V.name, msg = msg }) end
end

---------------------------------------------------------------- durum
local function statusMsg()
  local job = R.job
  return {
    t = "status", name = V.name, kind = V.kind, caps = V.caps,
    pos = F.pos and { x = U.round(F.pos.x, 1), y = U.round(F.pos.y, 1), z = U.round(F.pos.z, 1) } or nil,
    heading = F.heading and U.round(F.heading) or nil, speed = U.round(F:speed(), 1),
    levels = sens:all(), channels = drv.values,
    job = job and job.id or nil, jobType = job and job.type or nil,
    text = R.text, err = R.err or drv.lastError, home = V.home, refuelStop = V.refuel,
  }
end

local function report() if R.server then net.send(R.server, statusMsg()) end end

---------------------------------------------------------------- is calistirma
local CANCEL = {}

local function checkCancel()
  if R.cancel then error(CANCEL, 0) end
end

local function tick()
  os.sleep(cfg.tick)
  checkCancel()
  if not F:update() and (F.posFail or 0) > 25 then error("konum okunamiyor (GPS?)", 0) end
end

local function waitPos()
  local n = 0
  while not F.pos do
    F:update()
    if F.pos then return end
    n = n + 1
    if n > 50 then error("konum okunamiyor (GPS?)", 0) end
    os.sleep(cfg.tick); checkCancel()
  end
end

-- Tek bacak ucus
local function flyLeg(target, opts)
  local c = fcfg
  local t0, best, bestT, settled = U.now(), math.huge, U.now(), nil
  while true do
    tick()
    local dist, dy = F:step(target, opts)
    local d3 = math.sqrt(dist * dist + dy * dy)
    local now = U.now()
    if d3 < best - 0.5 then best, bestT = d3, now end
    if opts.pass then
      if dist <= (opts.tol or 3) and math.abs(dy) <= (opts.tolY or 2) then return end
    elseif F:arrived(target, opts) then
      settled = settled or now
      if now - settled >= c.settleTime then return end
    else settled = nil end
    if now - bestT > (opts.stuckTime or c.stuckTime) then
      if dist <= (opts.tol or c.arriveDist) * 2.5 and math.abs(dy) <= (opts.tolY or c.arriveY) * 2 then
        log(string.format("yaklasik varis (%.1f blok)", dist))
        return
      end
      error(string.format("sikisti (%s hedef %s)", U.fmtPos(F.pos), U.fmtPos(target)), 0)
    end
    if now - t0 > (opts.timeout or c.timeout) then error("ucus zaman asimi", 0) end
  end
end

local function flyTo(target, opts)
  opts = opts or {}
  waitPos()
  local c = fcfg
  local cruise = opts.cruiseY or c.cruiseY
  if opts.cruise ~= false and cruise and U.hdist(F.pos, target) > c.cruiseMinDist then
    local cy = math.max(cruise, target.y)
    local p = F.pos
    if p.y < cy - 2 then flyLeg({ x = p.x, y = cy, z = p.z }, { pass = true, tol = 4, tolY = 2 }) end
    cy = math.max(cy, F.pos.y)
    flyLeg({ x = target.x, y = cy, z = target.z }, { pass = true, tol = 3, tolY = 3 })
  end
  flyLeg(target, opts)
end

-- Konumu koru; untilFn() true donene ya da timeout dolana kadar. Kosul saglandiysa true doner.
local function hold(target, untilFn, timeout, opts)
  opts = opts or {}
  waitPos()
  target = U.copy(target or F.pos)
  local t0 = U.now()
  while true do
    tick()
    if opts.dynamic then opts.dynamic(target) end
    F:step(target, opts)
    if untilFn and untilFn() then return true end
    if timeout and U.now() - t0 >= timeout then return false end
  end
end

local function makeCtx(job)
  local ctx = { vehicle = V, params = job.params, state = job.state or {}, home = R.home, refuel = R.refuel }
  local cleanups = {}
  job.state = ctx.state
  function ctx.save() U.saveFile(JOB_FILE, job) end
  function ctx.status(s) R.text = s; report() end
  function ctx.log(s) log(s) end
  function ctx.fmt(p) return U.fmtPos(p) end
  function ctx.pos() waitPos(); return U.copy(F.pos) end
  function ctx.time() return U.now() end
  function ctx.level(g) return sens:level(g) end
  function ctx.channel(n, v) return drv:set(n, v) end
  function ctx.hasChannel(n) return drv:has(n) end
  function ctx.flyTo(t, o) return flyTo(t, o) end
  function ctx.hold(t, fn, timeout, o) return hold(t, fn, timeout, o) end
  function ctx.wait(sec) return hold(nil, nil, sec) end
  function ctx.checkCancel() checkCancel() end
  function ctx.onCleanup(fn) cleanups[#cleanups + 1] = fn end
  ctx._cleanups = cleanups

  -- Durak eylemlerini konumu koruyarak yap
  function ctx.doActions(pos, actions)
    for _, a in ipairs(actions or {}) do
      if a.type == "wait" then
        ctx.status("bekliyor " .. a.time .. " sn"); hold(pos, nil, a.time)
      elseif a.type == "set" then
        drv:set(a.channel, a.value)
      elseif a.type == "load" or a.type == "unload" or a.type == "refuel" then
        local group = a.type == "refuel" and "fuel" or "cargo"
        local goal = a.fill or (a.type == "refuel" and cfg.fuelFull) or nil
        local cond
        if sens:has(group) then
          if a.type == "unload" then cond = function() return (sens:level(group) or 0) <= goal end
          else cond = function() return (sens:level(group) or 0) >= goal end end
        end
        ctx.status(a.type .. (cond and "" or " (sensor yok, sure bekleniyor)"))
        drv:set(a.channel, 1)
        local ok = hold(pos, cond, cond and a.timeout or (a.time or 10))
        drv:set(a.channel, 0)
        if cond and not ok then log(a.type .. " zaman asimi (" .. a.timeout .. " sn)") end
      end
    end
  end

  -- Yakit azsa yakit duragina gidip doldur, sonra donmeden devam et (cagiran kendi hedefine gider)
  function ctx.ensureFuel()
    if not sens:has("fuel") or not R.refuel then return end
    local lv = sens:level("fuel")
    if not lv or lv >= cfg.fuelLow then return end
    log(string.format("yakit az (%%%d), yakit duragina gidiliyor", math.floor(lv * 100)))
    ctx.status("yakit almaya gidiyor")
    flyTo(R.refuel, { heading = R.refuel.heading })
    ctx.doActions(R.refuel, R.refuel.actions or { { type = "refuel", channel = "refuel", timeout = 600 } })
  end
  return ctx
end

local function runJob(job)
  local mod = Jobs.get(job.type)
  R.cancel, R.cancelReason, R.err = false, nil, nil
  if not mod then
    if R.server then net.send(R.server, { t = "job_done", name = V.name, id = job.id, result = "failed", msg = "bilinmeyen is: " .. tostring(job.type) }) end
    return
  end
  U.saveFile(JOB_FILE, job)
  log("is basladi #" .. tostring(job.id) .. " " .. job.type)
  if R.server then net.send(R.server, { t = "job_ack", name = V.name, id = job.id }) end
  local ctx = makeCtx(job)
  local ok, err = pcall(mod.run, ctx, job.params)
  for _, fn in ipairs(ctx._cleanups) do pcall(fn) end
  local result, msg = "done", nil
  if not ok then
    if err == CANCEL then result, msg = "cancelled", R.cancelReason
    else result, msg = "failed", tostring(err); R.err = msg end
  end
  R.job = nil
  log("is bitti #" .. tostring(job.id) .. ": " .. result .. (msg and (" - " .. msg) or ""))
  R.text = result == "done" and "bos" or (result .. (msg and (": " .. msg) or ""))
  if fs.exists(JOB_FILE) then fs.delete(JOB_FILE) end
  F:update()
  R.anchor = U.copy(F.pos)
  if R.server then net.send(R.server, { t = "job_done", name = V.name, id = job.id, result = result, msg = msg }) end
  report()
end

local function pilotLoop()
  if fs.exists(JOB_FILE) then
    local j = U.loadFile(JOB_FILE)
    if type(j) == "table" and j.type then R.job = j; log("yarim kalan is devam ediyor #" .. tostring(j.id)) end
  end
  while true do
    if R.job then
      runJob(R.job)
      R.job, R.nextJob = R.nextJob, nil
      R.cancel = false
    elseif R.manual then
      F:update(); os.sleep(cfg.tick)
    else
      F:update()
      if not R.anchor and F.pos then R.anchor = U.copy(F.pos) end
      if V.idleHold ~= false and R.anchor then F:step(R.anchor) else F:idle() end
      os.sleep(cfg.tick)
    end
  end
end

local function startJob(job)
  if R.job then
    R.nextJob = job
    R.cancel, R.cancelReason = true, "yeni is geldi"
  else
    R.job = job
  end
end

---------------------------------------------------------------- ag
local function netLoop()
  while true do
    local id, msg = net.receive(5)
    if id and type(msg) == "table" then
      if msg.t == "server" or msg.t == "welcome" then
        if R.server ~= id then R.server = id; log("sunucu: #" .. id) end
        if msg.t == "welcome" then
          R.home, R.refuel = msg.home or R.home, msg.refuel or R.refuel
          report()
        end
      elseif id == R.server then
        if msg.t == "job" then
          if msg.home ~= nil then R.home = msg.home or nil end
          if msg.refuel ~= nil then R.refuel = msg.refuel or nil end
          startJob(msg.job)
        elseif msg.t == "cancel" then
          if R.job and (msg.id == nil or msg.id == R.job.id) then R.cancel, R.cancelReason = true, msg.reason or "iptal" end
        elseif msg.t == "estop" then
          R.nextJob = nil
          if R.job then R.cancel, R.cancelReason = true, "acil durdurma" end
          F:update(); R.anchor = U.copy(F.pos)
          log("ACIL DURDURMA")
        elseif msg.t == "set" then
          R.home, R.refuel = msg.home, msg.refuel
        elseif msg.t == "ping" then report() end
      end
    elseif not R.server then
      R.server = net.lookup(cfg.serverHost)
      if R.server then log("sunucu bulundu: #" .. R.server); report() end
    end
  end
end

-- gps2 yon kaynagi: burundaki isaretciden konum al
local function beaconLoop()
  if not drv.beaconId then while true do os.pullEvent("__never") end end
  while true do
    local id, msg = rednet.receive("aerofleet_beacon")
    if id == drv.beaconId and type(msg) == "table" and msg.x then drv.beacon = msg end
  end
end

local function heartbeatLoop()
  while true do
    report()
    os.sleep(cfg.heartbeat)
  end
end

---------------------------------------------------------------- terminal
local function testChannel(name, v, sec)
  if R.job then print("is calisirken test yapilamaz"); return end
  R.manual = true
  drv:set(name, v)
  os.sleep(sec)
  drv:set(name, 0)
  if name == "lift" then drv:set("lift", fcfg.hoverLift) end
  R.manual = false
end

local function calib()
  if R.job then print("is calisirken kalibrasyon yapilamaz"); return end
  R.manual = true
  for _, ch in ipairs({ "lift", "thrust", "yaw", "strafe" }) do
    if drv:has(ch) then
      F:update()
      local p0, h0 = U.copy(F.pos), F.heading
      print(ch .. " +0.5 (3 sn)...")
      drv:set(ch, 0.5)
      for _ = 1, 15 do os.sleep(0.2); F:update() end
      drv:set(ch, ch == "lift" and fcfg.hoverLift or 0)
      local p1, h1 = F.pos, F.heading
      if p0 and p1 then
        local dx, dy, dz = p1.x - p0.x, p1.y - p0.y, p1.z - p0.z
        print(string.format("  hareket dx=%.1f dy=%.1f dz=%.1f", dx, dy, dz))
        if ch == "lift" then
          print(dy > 0.3 and "  OK (yukseldi)" or "  ! yukselmedi: invert ya da hoverLift/kLift ayarla")
        elseif ch == "yaw" then
          if h0 and h1 then
            local dh = U.angleDiff(h1, h0)
            print(string.format("  yon %d -> %d (%+d)", h0, h1, dh))
            print(dh > 2 and "  OK (saga dondu)" or "  ! saga donmedi: yaw invert = true gerekebilir")
          else print("  yon okunamadi (heading kaynagi 'motion' ise once thrust testine bakin)") end
        elseif h1 then
          local hr = math.rad(h1)
          local fwd = dx * math.cos(hr) + dz * math.sin(hr)
          local right = -dx * math.sin(hr) + dz * math.cos(hr)
          local v = ch == "thrust" and fwd or right
          print(string.format("  ileri=%.1f sag=%.1f", fwd, right))
          print(v > 0.3 and "  OK" or ("  ! beklenen yone gitmedi: " .. ch .. " invert = true gerekebilir"))
        end
      end
      os.sleep(3)
    end
  end
  F:update(); R.anchor = U.copy(F.pos)
  R.manual = false
  print("Kalibrasyon bitti.")
end

local HELP = [[
status            durum
pose              konum / yon / hiz
levels            sensor seviyeleri
channels          kanallar ve degerleri
test <kanal> <deger> [sn]   kanali dene
calib             hareket kanallarini olc
goto <x> <y> <z>  (yerel) konuma git
home              eve don
cancel            isi iptal et
log               son kayitlar]]

local function shellLoop()
  print("Aerofleet arac: " .. V.name .. " (" .. (V.kind or "?") .. ")  'help' yazin")
  while true do
    write("> ")
    local line = read()
    local a = U.split(line or "")
    local c = a[1]
    if c == "help" then print(HELP)
    elseif c == "status" then
      print("Is: " .. (R.job and (R.job.type .. " #" .. tostring(R.job.id)) or "-") .. "  Durum: " .. tostring(R.text))
      print("Sunucu: " .. (R.server and ("#" .. R.server) or "yok") .. "  Ev: " .. tostring(R.home and R.home.name or "-"))
      if R.err then print("Hata: " .. R.err) end
    elseif c == "pose" then
      F:update()
      print(string.format("konum %s  yon %s  hiz %.1f (dikey %.1f)", U.fmtPos(F.pos), tostring(F.heading and U.round(F.heading)),
        F:hspeed(), F.vel.y))
    elseif c == "levels" then
      for k, v in pairs(sens:all()) do print(k .. ": " .. (v and (math.floor(v * 100) .. "%") or "?")) end
    elseif c == "channels" then
      for _, n in ipairs(drv:channelNames()) do print(U.pad(n, 10) .. drv:get(n)) end
    elseif c == "test" and a[2] then
      if not drv:has(a[2]) then print("kanal yok") else testChannel(a[2], tonumber(a[3]) or 1, tonumber(a[4]) or 2) end
    elseif c == "calib" then calib()
    elseif c == "goto" and tonumber(a[4]) then
      startJob({ id = "local", type = "goto", params = { target = { x = tonumber(a[2]), y = tonumber(a[3]), z = tonumber(a[4]) } } })
    elseif c == "home" then startJob({ id = "local", type = "home", params = {} })
    elseif c == "cancel" then if R.job then R.cancel, R.cancelReason = true, "terminalden iptal" end
    elseif c == "log" then for _, l in ipairs(R.logs) do print(l) end
    elseif c and c ~= "" then print("bilinmeyen komut, 'help'") end
  end
end

---------------------------------------------------------------- basla
net.open()
R.server = net.lookup(cfg.serverHost)
parallel.waitForAny(pilotLoop, netLoop, heartbeatLoop, shellLoop, beaconLoop)
