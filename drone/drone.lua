-- Kargo Drone - ucus bilgisayari
-- CC:Tweaked + Create Aeronautics (Simulated) + Create: Avionics
--
-- Kullanim:
--   drone setup   -> sensorleri bulur, motor/swivel/pod'lari tek tek test edip koselere esler
--   drone         -> ucus programi (klavye veya cep kumandasi ile)
--
-- 4 kose: fl=on-sol fr=on-sag bl=arka-sol br=arka-sag
-- Her kosede: "egim" motoru -> swivel bearing (pervaneyi eger)
--             "hiz" motoru  -> propeller bearing (itki)
-- Hiz motoru swivel'in uzerindeki alt-gemideyse avionics controller onu goremez;
-- o zaman yanina kucuk bir bilgisayar (pod.lua) konur ve hiz komutu ender modemle gider.

local args = { ... }
local M = {}

local CFG_PATH = "/drone.cfg"
local STATE_PATH = "/drone.state"
local PROTO = "kargo_drone"
local POD_PROTO = "kargo_drone_pod"

local CORNERS = {
  fl = { x = -1, y = 1, label = "on-sol" },
  fr = { x = 1, y = 1, label = "on-sag" },
  bl = { x = -1, y = -1, label = "arka-sol" },
  br = { x = 1, y = -1, label = "arka-sag" },
}
local ORDER = { "fl", "fr", "bl", "br" }
-- Gemi govde ekseninde "on" yonu (montaj anindaki dunya yonu = govde ekseni)
local FRONT = { north = { 0, 0, -1 }, south = { 0, 0, 1 }, east = { 1, 0, 0 }, west = { -1, 0, 0 } }

local DEFAULTS = {
  hoverRPM = 100,   -- havada asili kalmak icin tahmini RPM (ucarken kendini ogrenir)
  maxRPM = 256, minRPM = 0,
  takeoffHeight = 3, -- kalkista bu kadar yukselir
  maxClimb = 4,     -- m/s
  kAlt = 0.8,       -- irtifa hatasi -> dikey hiz hedefi
  kpVz = 14, kiVz = 8, iMax = 200, -- dikey hiz -> RPM
  kpAtt = 1, kdAtt = 1, kiAtt = 0.2, -- denge kazanci (hover 100 RPM icin, RPM / derece)
  iAttMax = 60,     -- dengesiz yuk (kargo bir kenarda) icin kalici duzeltme siniri (RPM)
  levelBody = true, -- govde hep duz kalir, sadece kanatlar egilir (kargo dokulmesin)
  levelTol = 3, levelMax = 10,     -- govde bu kadar egilirse (derece) kanat egimi azaltilir / durur
  maxAtt = 15, attPerTilt = 0.6,   -- levelBody=false ise: egilmeyen eksende govdeyi egerek hareket
  maxSpeed = 10, kVel = 3, maxTilt = 20, -- yatay hiz (m/s), pervane egimi siniri (derece)
  accel = 3,        -- yatay hizlanma siniri (m/s^2): yumusak kalkis/durus
  tiltRate = 15,    -- kanat egimi en fazla bu hizla degisir (derece/sn)
  kffRate = 0.05, ffMax = 10, -- kanat egiminin govdeyi devirme etkisini ogrenme hizi / siniri
  maxYawRate = 45, kYaw = 0.4, yawSign = 1,
  maxTiltRPM = 24, tiltDeadband = 0.4,
  landSpeed = 1.5,
  cruiseHeight = 20, autoArrive = 4, autoLand = true,
  winchRPM = 32,
}

-- ---------------------------------------------------------------- yardimcilar
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function round(v) return v >= 0 and math.floor(v + 0.5) or -math.floor(-v + 0.5) end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function sign(v) return v < 0 and -1 or 1 end
local function now() return os.epoch("utc") / 1000 end
M.clamp, M.round, M.DEFAULTS = clamp, round, DEFAULTS

function M.vectors(front)
  local f = FRONT[front] or FRONT.north
  -- sag = on'un yukaridan bakinca saat yonunde 90 derece donmusu
  return f, { -f[3], 0, f[1] }
end

-- Gimbal sensorunden (govde ekseninde) burun/yatis/donus hesabi.
-- pitch: burun yukari +, roll: sag taraf asagi +, yawRate: saga donus + (derece/sn)
function M.attitude(cfg, g, w, F, R)
  local gl = math.sqrt(dot(g, g))
  if gl < 1e-6 then return 0, 0, 0 end
  local u = { -g[1] / gl, -g[2] / gl, -g[3] / gl } -- govde ekseninde "dunya yukari"
  local pitch = math.deg(math.asin(clamp(dot(F, u), -1, 1)))
  local roll = math.deg(math.asin(clamp(-dot(R, u), -1, 1)))
  local yawRate = -dot(w, u) * (cfg.yawSign or 1)
  return pitch, roll, yawRate
end

function M.layout(cfg)
  local L = { tiltF = false, tiltS = false }
  for _, k in ipairs(ORDER) do
    local c = cfg.corners and cfg.corners[k]
    if c then
      local axis = c.swivel and c.axis or nil
      L[#L + 1] = { key = k, x = CORNERS[k].x, y = CORNERS[k].y, axis = axis }
      if axis == "f" then L.tiltF = true elseif axis == "s" then L.tiltS = true end
    end
  end
  return L
end

-- ---------------------------------------------------------------- kontrol
-- s: sensor verisi, cmd: {fwd, side, up, yaw} (-1..1), st: kalici durum
-- donus: out.rpm[k] (itki RPM, isaretsiz), out.tilt[k] (derece; + = ileri/saga iter)
function M.control(cfg, st, s, cmd, dt, L)
  local out = { rpm = {}, tilt = {} }
  if not st.armed then
    for _, c in ipairs(L) do out.rpm[c.key] = 0; out.tilt[c.key] = 0 end
    st.iz, st.altHold, st.prevPitch, st.vfSp, st.vsSp, st.ip, st.ir = 0, nil, nil, 0, 0, 0, 0
    st.tilt = {}
    return out
  end
  st.iz = st.iz or 0
  st.pitchRate, st.rollRate = st.pitchRate or 0, st.rollRate or 0
  if st.prevPitch and dt > 0 then
    local a = clamp(dt / 0.15, 0, 1)
    st.pitchRate = st.pitchRate + a * ((s.pitch - st.prevPitch) / dt - st.pitchRate)
    st.rollRate = st.rollRate + a * ((s.roll - st.prevRoll) / dt - st.rollRate)
  end
  st.prevPitch, st.prevRoll = s.pitch, s.roll

  -- dikey: irtifa tut / tirman / in
  local vzSp
  if st.mode == "land" then
    vzSp = -cfg.landSpeed
  elseif cmd.up ~= 0 then
    vzSp = cmd.up * cfg.maxClimb
    st.altHold = nil
  else
    if not st.altHold then st.altHold = s.alt + s.vz * 0.5 end
    vzSp = clamp(cfg.kAlt * (st.altHold - s.alt), -cfg.maxClimb, cfg.maxClimb)
  end
  -- kazanclar hover RPM'ine oranlanir: agir drone (yuksek hover RPM) ayni tepkiyi verir
  local sc = math.max(cfg.hoverRPM, 20) / 100
  local ez = vzSp - s.vz
  st.iz = clamp(st.iz + cfg.kiVz * sc * ez * dt, -cfg.iMax * sc, cfg.iMax * sc)
  local collective = cfg.hoverRPM + st.iz + cfg.kpVz * sc * ez
  st.vzSp = vzSp

  -- duz govde: kanatlarin egilemedigi eksende hareket yok; A/D o zaman donus olur
  local level = cfg.levelBody ~= false
  local fwdCmd, sideCmd, yawCmd = cmd.fwd, cmd.side, cmd.yaw
  if level and not L.tiltS then yawCmd, sideCmd = clamp(yawCmd + sideCmd, -1, 1), 0 end
  if level and not L.tiltF then fwdCmd = 0 end

  -- yatay hiz hedefi yumusakca degisir (ani hizlanma/fren yok)
  local step = cfg.accel * dt
  st.vfSp = (st.vfSp or 0) + clamp(fwdCmd * cfg.maxSpeed - (st.vfSp or 0), -step, step)
  st.vsSp = (st.vsSp or 0) + clamp(sideCmd * cfg.maxSpeed - (st.vsSp or 0), -step, step)

  -- yatay: hiz sensoru varsa hiz kontrolu (birakinca yerinde durur), yoksa dogrudan egim
  local aF, aS
  if s.vf then aF = cfg.kVel * (st.vfSp - s.vf) else aF = st.vfSp / cfg.maxSpeed * cfg.maxTilt end
  if s.vs then aS = cfg.kVel * (st.vsSp - s.vs) else aS = st.vsSp / cfg.maxSpeed * cfg.maxTilt end
  aF, aS = clamp(aF, -cfg.maxTilt, cfg.maxTilt), clamp(aS, -cfg.maxTilt, cfg.maxTilt)
  local fwdTilt, sideTilt, pitchSp, rollSp = 0, 0, 0, 0
  if L.tiltF then fwdTilt = aF elseif not level then pitchSp = clamp(-aF * cfg.attPerTilt, -cfg.maxAtt, cfg.maxAtt) end
  if L.tiltS then sideTilt = aS elseif not level then rollSp = clamp(aS * cfg.attPerTilt, -cfg.maxAtt, cfg.maxAtt) end
  -- govde egilmeye baslarsa once duzelt: kanat egimini azalt
  local lean = math.max(math.abs(s.pitch), math.abs(s.roll))
  local auth = clamp(1 - (lean - cfg.levelTol) / math.max(cfg.levelMax - cfg.levelTol, 1), 0, 1)
  fwdTilt, sideTilt = fwdTilt * auth, sideTilt * auth
  st.auth = auth
  local yawEff = clamp(cfg.kYaw * (yawCmd * cfg.maxYawRate - s.yawRate), -cfg.maxTilt, cfg.maxTilt)

  -- denge: on/arka ve sag/sol itki farki
  -- integral: kargo bir kenara yigilsa ya da kanat itkisi govdeyi devirmeye calissa da duz kalir
  local iLim = cfg.iAttMax * sc
  st.ip = clamp((st.ip or 0) + cfg.kiAtt * sc * (pitchSp - s.pitch) * dt, -iLim, iLim)
  st.ir = clamp((st.ir or 0) + cfg.kiAtt * sc * (s.roll - rollSp) * dt, -iLim, iLim)
  -- kanat egimi govdeyi ne kadar deviriyor? ucarken ogrenilir, egimle birlikte onceden karsilanir
  local fT, sT = st.tilt and st.tilt.__f or 0, st.tilt and st.tilt.__s or 0
  if cfg.kffRate > 0 then
    cfg.ffF = clamp((cfg.ffF or 0) + cfg.kffRate * (pitchSp - s.pitch) * fT / cfg.maxTilt * dt, -cfg.ffMax, cfg.ffMax)
    cfg.ffS = clamp((cfg.ffS or 0) + cfg.kffRate * (s.roll - rollSp) * sT / cfg.maxTilt * dt, -cfg.ffMax, cfg.ffMax)
  end
  local pitchOut = st.ip + sc * ((cfg.ffF or 0) * fT + cfg.kpAtt * (pitchSp - s.pitch) - cfg.kdAtt * st.pitchRate)
  local rollOut = st.ir + sc * ((cfg.ffS or 0) * sT + cfg.kpAtt * (s.roll - rollSp) + cfg.kdAtt * st.rollRate)

  for _, c in ipairs(L) do
    local t = 0
    if c.axis == "f" then t = fwdTilt - c.x * yawEff        -- sol ileri + sag geri = saga don
    elseif c.axis == "s" then t = sideTilt + c.y * yawEff end -- on saga + arka sola = saga don
    t = clamp(t, -cfg.maxTilt, cfg.maxTilt)
    st.tilt = st.tilt or {}
    local prevT = st.tilt[c.key] or 0
    t = prevT + clamp(t - prevT, -cfg.tiltRate * dt, cfg.tiltRate * dt)
    st.tilt[c.key] = t
    out.tilt[c.key] = t
    local lift = collective / math.max(math.cos(math.rad(t)), 0.5)
    out.rpm[c.key] = clamp(lift + pitchOut * c.y + rollOut * c.x, cfg.minRPM, cfg.maxRPM)
  end
  st.tilt.__f, st.tilt.__s = fwdTilt, sideTilt
  out.collective = collective
  return out
end

-- ---------------------------------------------------------------- dosya
local function loadTable(path)
  if not fs.exists(path) then return nil end
  local f = fs.open(path, "r"); local d = f.readAll(); f.close()
  return textutils.unserialize(d)
end
local function saveTable(path, t)
  local f = fs.open(path, "w"); f.write(textutils.serialize(t)); f.close()
end
local function loadCfg()
  local cfg = loadTable(CFG_PATH) or {}
  for k, v in pairs(DEFAULTS) do if cfg[k] == nil then cfg[k] = v end end
  cfg.corners = cfg.corners or {}
  return cfg
end

local function namesOfType(t)
  local out = {}
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, t) then out[#out + 1] = n end
  end
  table.sort(out)
  return out
end

local function openModem()
  local found
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "modem") and peripheral.call(n, "isWireless") then
      rednet.open(n); found = n
    end
  end
  return found
end

-- ---------------------------------------------------------------- kurulum
local function ask(prompt, default)
  write(prompt .. (default ~= nil and (" [" .. tostring(default) .. "]") or "") .. ": ")
  local a = read()
  if a == "" and default ~= nil then return tostring(default) end
  return a
end
local function askChoice(prompt, opts, default)
  while true do
    local a = ask(prompt .. " (" .. table.concat(opts, "/") .. ")", default):lower()
    for _, o in ipairs(opts) do if o == a then return o end end
    print("Gecersiz secim.")
  end
end
local function askYes(prompt, default)
  return askChoice(prompt, { "e", "h" }, default and "e" or "h") == "e"
end
local function askCorner(allowSkip)
  print("  1=on-sol 2=on-sag 3=arka-sol 4=arka-sag" .. (allowSkip and " 0=hicbiri" or ""))
  while true do
    local n = tonumber(ask("  Kose", nil))
    if n == 0 and allowSkip then return nil end
    if n and ORDER[n] then return ORDER[n] end
  end
end

local function setRPM(name, rpm) peripheral.call(name, "setGeneratedSpeed", round(rpm)) end
local function angleOf(name) return peripheral.call(name, "getTargetAngle") end

-- swivel'i kapali dongu ile bir aciya getir
local function tiltTo(motor, swivel, rpmDir, target, timeout)
  local t0 = now()
  while now() - t0 < (timeout or 6) do
    local err = target - angleOf(swivel)
    if math.abs(err) < 0.3 then break end
    local r = clamp(round(err * 0.5 * rpmDir), -6, 6)
    if r == 0 then r = sign(err) * rpmDir end
    setRPM(motor, r)
    sleep(0.05)
  end
  setRPM(motor, 0)
end

local function setup()
  term.clear(); term.setCursorPos(1, 1)
  print("=== Kargo Drone Kurulum ===")
  local cfg = loadCfg()
  local modem = openModem()
  if not modem then print("UYARI: kablosuz/ender modem yok; kumanda ve pod'lar calismaz.") end

  cfg.gimbal = namesOfType("gimbal_sensor")[1]
  cfg.alt = namesOfType("altitude_sensor")[1]
  cfg.nav = namesOfType("navigation_table")[1]
  if not cfg.gimbal or not cfg.alt then
    error("Gimbal sensor ve altitude sensor gerekli (avionics controller + kablo ile bagli olmali).", 0)
  end
  print("Gimbal : " .. cfg.gimbal)
  print("Irtifa : " .. cfg.alt)
  print("Nav    : " .. (cfg.nav or "yok (otopilot kapali)"))

  print("")
  print("Drone'u monte ettiginiz (assemble) anda ON tarafi")
  print("hangi yone bakiyordu? (F3 ekraninda Facing)")
  cfg.front = askChoice("On yonu", { "north", "south", "east", "west" }, cfg.front or "north")
  local F, R = M.vectors(cfg.front)

  cfg.velF, cfg.velS = nil, nil
  local idx = { x = 1, y = 2, z = 3 }
  for _, n in ipairs(namesOfType("velocity_sensor")) do
    local i = idx[peripheral.call(n, "getAxis")]
    if i and F[i] ~= 0 and not cfg.velF then cfg.velF = { name = n, sign = F[i] }
    elseif i and R[i] ~= 0 and not cfg.velS then cfg.velS = { name = n, sign = R[i] } end
  end
  print("Hiz sensoru ileri: " .. (cfg.velF and cfg.velF.name or "YOK") ..
    ", yan: " .. (cfg.velS and cfg.velS.name or "YOK"))
  if not (cfg.velF and cfg.velS) then print("  (sensorsuz drone birakinca kayar; 2 velocity sensor onerilir)") end

  -- egim motorlarini swivel'lerle esle: her motoru azicik cevir, hangi swivel oynadi?
  local motors = namesOfType("Create_CreativeMotor")
  local swivels = namesOfType("swivel_bearing")
  print("")
  print(#motors .. " creative motor, " .. #swivels .. " swivel bearing bulundu.")
  print("Drone YERDE ve pervaneler DIK olmali. Enter...")
  read()
  local pairOf, rpmDirOf, rateOf, free = {}, {}, {}, {}
  for _, m in ipairs(motors) do
    local before = {}
    for _, s in ipairs(swivels) do before[s] = angleOf(s) end
    local t0 = now()
    setRPM(m, 4); sleep(0.5); setRPM(m, 0)
    local el = now() - t0
    sleep(0.3)
    local best, bestD = nil, 0
    for _, s in ipairs(swivels) do
      local d = angleOf(s) - before[s]
      if math.abs(d) > 1 and math.abs(d) > math.abs(bestD) then best, bestD = s, d end
    end
    if best and not pairOf[best] then
      pairOf[best], rpmDirOf[best] = m, sign(bestD)
      rateOf[best] = math.abs(bestD) / (4 * el) -- derece / (RPM*sn)
      tiltTo(m, best, rpmDirOf[best], before[best])
    else
      free[#free + 1] = m
    end
  end

  cfg.corners = {}
  for _, k in ipairs(ORDER) do cfg.corners[k] = {} end
  local swList = {}
  for s in pairs(pairOf) do swList[#swList + 1] = s end
  table.sort(swList)
  for _, s in ipairs(swList) do
    local m = pairOf[s]
    local zero = angleOf(s)
    print("")
    print("Bir pervane 20 derece egilecek, izleyin...")
    tiltTo(m, s, rpmDirOf[s], zero + 20)
    print("Hangi kosedeki pervane egildi?")
    local k = askCorner(false)
    local dir = askChoice("Pervanenin TEPESI hangi yone egildi?", { "on", "arka", "sag", "sol" })
    tiltTo(m, s, rpmDirOf[s], zero)
    local c = cfg.corners[k]
    c.swivel, c.tiltMotor, c.zero, c.rpmDir = s, m, zero, rpmDirOf[s]
    c.axis = (dir == "on" or dir == "arka") and "f" or "s"
    c.tiltSign = (dir == "on" or dir == "sag") and 1 or -1
    c.kTilt = clamp(5 / math.max(rateOf[s], 0.1), 0.2, 4)
    print("  -> " .. CORNERS[k].label .. " egim tamam (lock modu: " ..
      tostring(peripheral.call(s, "getLockingMode")) .. ")")
  end

  -- hiz suruculeri: kalan motorlar + pod bilgisayarlar
  local drivers = {}
  for _, m in ipairs(free) do drivers[#drivers + 1] = { motor = m } end
  if modem then
    rednet.broadcast({ t = "ping" }, POD_PROTO)
    local stop = os.startTimer(1.5)
    while true do
      local e, a, b, c = os.pullEvent()
      if e == "timer" and a == stop then break end
      if e == "rednet_message" and c == POD_PROTO and type(b) == "table" and b.t == "pong" then
        if b.master == nil or b.master == os.getComputerID() then drivers[#drivers + 1] = { pod = a }
        else print("Pod #" .. a .. " baska drone'a bagli, atlandi.") end
      end
    end
  end
  local function drive(d, rpm)
    if d.pod then rednet.send(d.pod, { t = "spd", v = rpm }, POD_PROTO) else setRPM(d.motor, rpm) end
  end
  local leftover = {}
  for _, d in ipairs(drivers) do
    print("")
    print((d.pod and ("Pod #" .. d.pod) or d.motor) .. " 48 RPM ile 3 sn donuyor...")
    drive(d, 48); sleep(3); drive(d, 0)
    print("Hangi kosenin PERVANESI dondu? (pervane degil de baska sey dondu ise 0)")
    local k = askCorner(true)
    if k then
      local c = cfg.corners[k]
      c.speed = d.pod and { pod = d.pod } or { motor = d.motor }
      c.speedSign = askYes("Pervane havayi ASAGI itiyor muydu (drone'u kaldiran yon)?", true) and 1 or -1
      if d.pod then rednet.send(d.pod, { t = "bind", corner = k }, POD_PROTO) end
    elseif d.motor then
      leftover[#leftover + 1] = d.motor
    end
  end

  cfg.winch = nil
  for _, m in ipairs(leftover) do
    if askYes(m .. " vinc (halat) motoru mu?", false) then cfg.winch = m; break end
  end

  print("")
  local ids = ask("Kumanda cep bilgisayari ID'leri (virgulle, bos=herkes)", "")
  cfg.pilots = {}
  for id in ids:gmatch("%d+") do cfg.pilots[#cfg.pilots + 1] = tonumber(id) end
  cfg.name = ask("Drone adi", cfg.name or ("drone" .. os.getComputerID()))

  local ok = true
  for _, k in ipairs(ORDER) do
    local c = cfg.corners[k]
    if not c.speed then ok = false; print("EKSIK: " .. CORNERS[k].label .. " hiz motoru") end
    if not c.swivel then print("Not: " .. CORNERS[k].label .. " egimsiz (sabit pervane)") end
  end
  saveTable(CFG_PATH, cfg)
  print(ok and "Kurulum kaydedildi. 'drone' ile baslatin." or "Kaydedildi ama eksik kose var; ucmaz.")
end

-- ---------------------------------------------------------------- ucus
local function fly()
  local cfg = loadCfg()
  if not cfg.gimbal then error("Once 'drone setup' calistirin.", 0) end
  for _, k in ipairs(ORDER) do
    if not (cfg.corners[k] and cfg.corners[k].speed) then error("Kurulum eksik: " .. k .. ". 'drone setup'", 0) end
  end
  local modem = openModem()
  local F, R = M.vectors(cfg.front)
  local L = M.layout(cfg)

  local function wrap(n) return n and peripheral.wrap(n) or nil end
  local gimbal, altS, nav = wrap(cfg.gimbal), wrap(cfg.alt), wrap(cfg.nav)
  local velF = cfg.velF and wrap(cfg.velF.name)
  local velS = cfg.velS and wrap(cfg.velS.name)
  local winch = wrap(cfg.winch)
  if not gimbal or not altS then error("Sensorlere ulasilamiyor (avionics controller / kablo?)", 0) end
  local rt = {}
  for _, k in ipairs(ORDER) do
    local c = cfg.corners[k]
    rt[k] = {
      cfg = c,
      swivel = wrap(c.swivel), tiltMotor = wrap(c.tiltMotor),
      speedMotor = c.speed.motor and wrap(c.speed.motor) or nil,
    }
  end

  local st = { armed = false, mode = "manuel", iz = 0 }
  local saved = loadTable(STATE_PATH)
  local msg = ""
  if cfg.levelBody ~= false and not L.tiltS then msg = "Govde duz modu: A/D de doner" end
  if cfg.levelBody ~= false and not L.tiltF then msg = "Govde duz modu: kanatlar ileri egilmiyor, W/S calismaz" end
  local function saveState()
    saveTable(STATE_PATH, { armed = st.armed, mode = st.mode })
    if not st.armed then saveTable(CFG_PATH, cfg) end -- ogrenilen hover RPM'i sakla
  end
  if saved and saved.armed then
    -- yeniden baslatma (chunk yuklendi vb.) havadayken: kaldigi yerden devam
    st.armed, st.mode = true, (saved.mode == "land") and "land" or "manuel"
    msg = "Yeniden baslatildi, irtifa tutuluyor"
  end

  local s = {}
  local function readSensors()
    local g, w = gimbal.getGravity(), gimbal.getAngularRates()
    s.pitch, s.roll, s.yawRate = M.attitude(cfg, g, w, F, R)
    s.alt, s.vz = altS.getHeight(), altS.getVerticalSpeed()
    s.vf = velF and velF.getVelocity() * cfg.velF.sign or nil
    s.vs = velS and velS.getVelocity() * cfg.velS.sign or nil
    s.ang = {}
    for _, k in ipairs(ORDER) do
      if rt[k].swivel then s.ang[k] = rt[k].swivel.getTargetAngle() end
    end
    s.nav = nil
    if nav and nav.hasTarget() then
      s.nav = { bearing = nav.getBearing(), dist = nav.getDistanceToTarget(), vOff = nav.getVerticalOffsetToTarget() }
    end
  end

  -- girdiler
  local held, remote, remoteIds, killAt = {}, nil, {}, 0
  local KEYMAP = {
    [keys.w] = { "fwd", 1 }, [keys.s] = { "fwd", -1 },
    [keys.d] = { "side", 1 }, [keys.a] = { "side", -1 },
    [keys.e] = { "yaw", 1 }, [keys.q] = { "yaw", -1 },
    [keys.space] = { "up", 1 }, [keys.leftShift] = { "up", -1 },
    [keys.z] = { "winch", 1 }, [keys.x] = { "winch", -1 },
  }
  local function allowed(id)
    if #cfg.pilots == 0 then return true end
    for _, p in ipairs(cfg.pilots) do if p == id then return true end end
    return false
  end
  local function action(a)
    if a == "arm" then
      if not st.armed then
        st.armed, st.mode, st.iz = true, "manuel", 0
        st.landT, st.landStill = 0, 0
        st.altHold = s.alt and (s.alt + cfg.takeoffHeight) or nil
        msg = "Kalkis"
      else
        st.mode = "land"; st.landT, st.landStill = 0, 0; msg = "Iniliyor"
      end
      saveState()
    elseif a == "kill" then
      if now() - killAt < 1.5 then
        st.armed = false; msg = "ACIL DURDURMA"; saveState()
      else
        killAt = now(); msg = "Acil durdurma icin K'ye tekrar basin"
      end
    elseif a == "auto" then
      if st.mode == "auto" then st.mode = "manuel"; msg = "Otopilot kapali"
      elseif not nav then msg = "Navigation table yok"
      elseif st.armed then st.mode = "auto"; msg = "Otopilot: nav table hedefine"
      else msg = "Once kalkis yapin (T)" end
    end
  end
  local ACTKEYS = { [keys.t] = "arm", [keys.k] = "kill", [keys.g] = "auto" }

  local function inputLoop()
    while true do
      local e, a, b, c = os.pullEventRaw()
      if e == "terminate" then
        if st.armed then msg = "Ucarken kapatilamaz; once inin (T)" else return end
      elseif e == "key" and not b then
        if KEYMAP[a] then held[a] = true elseif ACTKEYS[a] then action(ACTKEYS[a]) end
      elseif e == "key_up" then
        held[a] = nil
      elseif e == "rednet_message" and c == PROTO and type(b) == "table" and allowed(a) then
        if b.t == "find" then
          rednet.send(a, { t = "here", name = cfg.name }, PROTO)
        elseif b.t == "cmd" then
          remote = { fwd = b.fwd or 0, side = b.side or 0, up = b.up or 0, yaw = b.yaw or 0, winch = b.winch or 0, at = now() }
          remoteIds[a] = now()
        elseif b.t == "act" then
          remoteIds[a] = now(); action(b.a)
        end
      end
    end
  end

  local function currentCmd()
    local cmd = { fwd = 0, side = 0, up = 0, yaw = 0, winch = 0 }
    local any = false
    for k in pairs(held) do local m = KEYMAP[k]; cmd[m[1]] = cmd[m[1]] + m[2]; any = true end
    if not any and remote and now() - remote.at < 1 then
      for k in pairs(cmd) do cmd[k] = clamp(remote[k] or 0, -1, 1) end
    end
    for k in pairs(cmd) do cmd[k] = clamp(cmd[k], -1, 1) end
    return cmd
  end

  local last = { rpm = {}, tilt = {}, podAt = {}, winch = nil }
  local function writeOutputs(out, cmd)
    local jobs = {}
    for _, k in ipairs(ORDER) do
      local r, c = rt[k], rt[k].cfg
      local rpm = round(out.rpm[k] * (c.speedSign or 1))
      if c.speed.pod then
        if rpm ~= last.rpm[k] or now() - (last.podAt[k] or 0) > 0.3 then
          rednet.send(c.speed.pod, { t = "spd", v = rpm }, POD_PROTO)
          last.rpm[k], last.podAt[k] = rpm, now()
        end
      elseif rpm ~= last.rpm[k] then
        last.rpm[k] = rpm
        jobs[#jobs + 1] = function() r.speedMotor.setGeneratedSpeed(rpm) end
      end
      if r.swivel and s.ang[k] then
        local target = c.zero + c.tiltSign * out.tilt[k]
        local err = target - s.ang[k]
        local mr = 0
        if math.abs(err) > cfg.tiltDeadband then
          mr = clamp(round(err * c.kTilt * c.rpmDir), -cfg.maxTiltRPM, cfg.maxTiltRPM)
          if mr == 0 then mr = sign(err) * c.rpmDir end
        end
        if mr ~= last.tilt[k] then
          last.tilt[k] = mr
          jobs[#jobs + 1] = function() r.tiltMotor.setGeneratedSpeed(mr) end
        end
      end
    end
    if winch then
      local w = round(cmd.winch * cfg.winchRPM)
      if w ~= last.winch then last.winch = w; jobs[#jobs + 1] = function() winch.setGeneratedSpeed(w) end end
    end
    if #jobs > 0 then parallel.waitForAll(table.unpack(jobs)); return true end
    return false
  end

  local function draw(out, cmd)
    term.setCursorPos(1, 1); term.clear()
    local function line(t) print(t) end
    local modeName = ({ manuel = "manuel", auto = "otopilot", land = "inis" })[st.mode] or st.mode
    line(cfg.name .. "  " .. (st.armed and "[AKTIF]" or "[KAPALI]") .. " mod:" .. modeName)
    line(string.format("Irtifa %.1f hedef %s  Vz %+.1f", s.alt or 0,
      st.altHold and string.format("%.1f", st.altHold) or "-", s.vz or 0))
    line(string.format("Burun %+.1f Yatis %+.1f Donus %+.0f", s.pitch or 0, s.roll or 0, s.yawRate or 0))
    line(string.format("Hiz ileri %s yan %s",
      s.vf and string.format("%+.1f", s.vf) or "-", s.vs and string.format("%+.1f", s.vs) or "-"))
    local r, t = {}, {}
    for _, k in ipairs(ORDER) do
      r[#r + 1] = string.format("%s%4d", k, round(out.rpm[k] or 0))
      t[#t + 1] = string.format("%s%+3d", k, round(out.tilt[k] or 0))
    end
    line("RPM  " .. table.concat(r, " "))
    line("Egim " .. table.concat(t, " "))
    line(string.format("Hover %.0f  I %+.0f  kanat %d%%", cfg.hoverRPM, st.iz or 0, round((st.auth or 1) * 100)))
    if s.nav then line(string.format("Hedef %.0fm yon %+.0f", s.nav.dist, s.nav.bearing)) end
    line("")
    line("T kalk/in  KK acil  G oto  Z/X vinc")
    line("WASD hareket  QE don  Space/Shift yuksek")
    if msg ~= "" then line("> " .. msg) end
  end

  local function controlLoop()
    local prev = now()
    local frame, sensorErr, hoverT, telT = 0, 0, 0, 0
    local out = { rpm = {}, tilt = {} }
    while true do
      local t = now()
      local dt = clamp(t - prev, 0.01, 0.5)
      prev = t
      local okS, errS = pcall(readSensors)
      local cmd = currentCmd()
      if okS then
        sensorErr = 0
        if st.armed and st.altHold == nil and st.mode ~= "land" and cmd.up == 0 then st.altHold = s.alt end
        if st.mode == "land" and cmd.up > 0 then st.mode = "manuel"; msg = "Inis iptal" end

        -- otopilot: nav table hedefine git
        if st.mode == "auto" then
          if cmd.fwd ~= 0 or cmd.side ~= 0 or cmd.yaw ~= 0 or cmd.up ~= 0 then
            st.mode = "manuel"; msg = "Otopilot iptal (elle kumanda)"
          elseif not s.nav then
            msg = "Otopilot: hedef yok, bekleniyor"
          else
            local n = s.nav
            local horiz = math.sqrt(math.max(0, n.dist * n.dist - n.vOff * n.vOff))
            cmd.yaw = clamp(n.bearing / 45, -1, 1)
            if horiz > cfg.autoArrive then
              cmd.fwd = math.abs(n.bearing) < 25 and clamp(horiz / 25, 0.15, 1) or 0
              st.altHold = s.alt + n.vOff + cfg.cruiseHeight
            else
              cmd.yaw = 0
              if cfg.autoLand then st.mode = "land"; st.landT, st.landStill = 0, 0; msg = "Hedefe varildi, iniliyor"
              else st.mode = "manuel"; msg = "Hedefe varildi" end
            end
          end
        end

        out = M.control(cfg, st, s, cmd, dt, L)

        -- inis algilama
        if st.armed and st.mode == "land" then
          st.landT = (st.landT or 0) + dt
          if math.abs(s.vz) < 0.1 then st.landStill = (st.landStill or 0) + dt else st.landStill = 0 end
          if st.landT > 3 and st.landStill > 1.5 then
            st.armed, st.mode = false, "manuel"; msg = "Inildi"
            saveState()
            out = M.control(cfg, st, s, cmd, dt, L)
          end
        end
        -- hover RPM ogrenme (sabit asili kalirken)
        if st.armed and st.mode ~= "land" and cmd.up == 0 and math.abs(s.vz) < 0.15
            and math.abs(st.vzSp or 1) < 0.2 and math.abs(s.pitch) < 3 and math.abs(s.roll) < 3 then
          hoverT = hoverT + dt
          if hoverT > 3 then
            local d = (st.iz or 0) * 0.5
            cfg.hoverRPM = clamp(cfg.hoverRPM + d, 10, cfg.maxRPM); st.iz = st.iz - d
            hoverT = 0
          end
        else
          hoverT = 0
        end
      else
        sensorErr = sensorErr + dt
        msg = "Sensor hatasi: " .. tostring(errS)
        if sensorErr > 3 and st.armed and st.mode ~= "land" then
          st.mode, st.landT, st.landStill = "land", 0, 0; msg = "Sensor yok -> inis"
        end
      end

      local yielded = writeOutputs(out, cmd)
      if not yielded then sleep(0.05) end

      frame = frame + 1
      if frame % 5 == 0 then draw(out, cmd) end
      if modem and t - telT > 0.25 then
        telT = t
        local tel = { t = "tel", name = cfg.name, armed = st.armed, mode = st.mode, alt = s.alt, vz = s.vz,
          vf = s.vf, vs = s.vs, pitch = s.pitch, roll = s.roll, hold = st.altHold, msg = msg,
          dist = s.nav and s.nav.dist, rpm = out.rpm }
        for id, at in pairs(remoteIds) do
          if t - at < 5 then rednet.send(id, tel, PROTO) else remoteIds[id] = nil end
        end
      end
    end
  end

  parallel.waitForAny(inputLoop, controlLoop)
  -- cikis (sadece yerdeyken): her seyi durdur
  for _, k in ipairs(ORDER) do
    local r = rt[k]
    if r.tiltMotor then pcall(r.tiltMotor.setGeneratedSpeed, 0) end
    if r.speedMotor then pcall(r.speedMotor.setGeneratedSpeed, 0) end
    if r.cfg.speed.pod then rednet.send(r.cfg.speed.pod, { t = "spd", v = 0 }, POD_PROTO) end
  end
  if winch then pcall(winch.setGeneratedSpeed, 0) end
  saveTable(CFG_PATH, cfg)
  term.clear(); term.setCursorPos(1, 1)
  print("Drone programi kapandi.")
end

-- ---------------------------------------------------------------- giris
if args[1] == "--lib" then return M end
if args[1] == "setup" then setup() else fly() end
