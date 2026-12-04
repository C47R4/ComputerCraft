-- Hover Arac - surus bilgisayari
-- CC:Tweaked + Create Aeronautics (Simulated) + Create: Avionics
--
-- Arac nozzle'li encased fan'larla kendini yerden (ve etraftaki bloklardan) uzak tutar.
-- Fanlar hem altta hem ustte oldugu icin arac SIRT USTU de ayni sekilde surulur:
-- W hep ileri, A/D hep (yukaridan bakinca) sola/saga doner.
--
-- Kanal = bilgisayarin hizini ayarlayabildigi bir Rotation Speed Controller (veya creative motor).
-- Bircok kanal ayni elektrik motorundan beslenir; motor sabit hizda doner, kanallarin
-- hizini kontrolculer belirler.
--   kaldirma (lift) : nozzle'li fan cifti (ust + alt). 1, 2 veya 4 kanal olabilir.
--   itis    (drive) : arkada yatay pervane(ler). Sol/sag hiz farki aracı dondurur.
--   takla   (air)   : sol ve sag kenarda dik (yukari bakan) pervaneler. Havada Q/E ile takla
--                     attirir, birakinca arac en yakin duz duruma (duz ya da sirt ustu) oturur.
--
-- Kullanim:
--   hover setup             -> sensorleri bulur, her kanali dondurup ne oldugunu sorar
--   hover                   -> surus (klavye ya da cep kumandasi)
--   hover ayar [ad] [deger] -> ayarlari listele / degistir
--   hover cevir <rol|kanal> -> yonu ters olan kanal(lar)i cevir (rol: kaldir / itis / takla / donus)

local args = { ... }
local M = {}

local CFG_PATH = "/hover.cfg"
local STATE_PATH = "/hover.state"
local PROTO = "hover_arac"

local FRONT = { north = { 0, 0, -1 }, south = { 0, 0, 1 }, east = { 1, 0, 0 }, west = { -1, 0, 0 } }
local UP = { 0, 1, 0 }

local DEFAULTS = {
  maxRPM = 256,
  -- kaldirma
  liftRPM = 160,   -- surus sirasinda fanlarin temel hizi (R / F ile degisir, kaydedilir)
  liftStep = 16, liftMin = 32,
  liftIdle = 0,
  -- yerden yukseklik tutma: asagi bakan radar + altitude sensor gerekir
  heightHold = true,
  holdHeight = 4, holdStep = 0.5, -- hedef: radarin yere uzakligi (blok); R/F ile +/- holdStep
  kH = 1.2,                       -- yukseklik hatasi -> dikey hiz hedefi (1/sn)
  holdClimb = 4, holdDescent = 4, -- en fazla tirmanma / alcalma hizi (m/s)
  kpH = 0.3, kiH = 0.25,          -- dikey hiz hatasi -> dikey guc (-1..1); kiH levitite gibi sabit
                                  -- bir kaldirma/agirlik farkini zamanla ogrenip karsilar
  holdLift = 160,                 -- dikey guc 1 iken kaldirma fanlarina eklenen RPM
  holdAir = 256,                  -- dikey guc 1 iken takla iticilerinin dikey itisi (asagi da iter)    -- ust/alt ayri kanalsa: o an GOGE bakan fanlarin hizi (yere bakanlar calisir)
  spinUp = 2,      -- calistirinca (T) fanlar bu surede (sn) hizlanir
  kVz = 25,        -- dikey hiz sonumu (RPM / (m/s)); altitude sensor varsa ziplamayi keser
  kpAtt = 3, kdAtt = 1.2, attMax = 80, -- kaldirma fanlariyla denge (RPM/derece, RPM/(derece/sn))
  -- itis
  driveRPM = 200,  -- W/S ile itis pervanesi hizi
  boostRPM = 256,  -- Alt (turbo)
  driveRate = 2.5, -- W/S tusu bu hizla (1/sn) tam guce cikar: yumusak kalkis
  maxYawRate = 120, -- A/D tam tusta donus hizi (derece/sn)
  kYaw = 2.5, yawFF = 100, yawMax = 256, -- donus kontrolu (RPM); tus birakilinca donusu durdurur
  -- tus birakilinca fren (velocity sensor gerekir): ileri-geri ve yana kaymayi sifirlar
  kBrake = 40, brakeMax = 256, -- itis pervaneleriyle (RPM / (m/s))
  kSide = 40,                  -- donus iticileriyle yana kaymayi durdurma (RPM / (m/s))
  -- takla (havada)
  airRollRate = 240, -- Q/E basiliyken takla hizi (derece/sn)
  kRoll = 1.0,       -- takla hizi kontrolu (RPM / (derece/sn))
  autoFlat = true,   -- Q/E birakilinca en yakin duz duruma (duz / sirt ustu) otur
  kpFlat = 2.5, kdFlat = 1.2,
  -- koselerde (on/arka) takla iticisi varsa burnu da hep yere paralel tutar (havada da)
  airLevel = true, kpPitch = 2.5, kdPitch = 1.2,
  airMax = 256,
  -- ziplama (Space)
  -- Space / Shift: basili tutuldukca yukari / asagi it
  jumpAir = 256,     -- Space'te takla iticilerinin yukari itisi (fanlar tam hiz)
  diveAir = 256,     -- Shift'te takla iticilerinin asagi itisi (fanlar durur)
  -- Ctrl + Space / Ctrl + Shift: burnu kaldir / indir
  noseAngle = 45,    -- burnun en fazla acisi (derece)
  noseRate = 90,     -- burun bu hizla (derece/sn) hedefe doner
  -- gyro: getAngularRates -> derece/sn olcegi (ucarken ogrenilir)
  gyroK = 57.2958, yawSign = 1,
}

-- ---------------------------------------------------------------- yardimcilar
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function round(v) return v >= 0 and math.floor(v + 0.5) or -math.floor(-v + 0.5) end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function sign(v) return v < 0 and -1 or 1 end
local function wrap180(a) return (a + 180) % 360 - 180 end
local atan2 = math.atan2 or math.atan
local function now() return os.clock() end
M.clamp, M.round, M.wrap180, M.DEFAULTS = clamp, round, wrap180, DEFAULTS

function M.vectors(front)
  local f = FRONT[front] or FRONT.north
  return f, { -f[3], 0, f[1] } -- on, sag
end

-- Gimbal'in yercekimi vektorunden (govde ekseninde) aracin durusu.
--  phi   : govdenin on eksen etrafinda donusu. 0 = duz, +-180 = sirt ustu, + = sag taraf asagi
--  pitch : burun yukari + (duz de sirt ustu de ayni anlam: dunyaya gore)
--  roll  : asin ile yatis (sag taraf dunyaya gore asagi +), kaldirma fanlarinin dengesi icin
--  up    : 1 duz, -1 sirt ustu
function M.attitude(g, F, R)
  local gl = math.sqrt(dot(g, g))
  if gl < 1e-6 then return nil end
  local u = { -g[1] / gl, -g[2] / gl, -g[3] / gl } -- govde ekseninde dunya yukari
  local a = {}
  a.u = u
  a.phi = math.deg(atan2(-dot(R, u), dot(UP, u)))
  a.pitch = math.deg(math.asin(clamp(dot(F, u), -1, 1)))
  a.roll = math.deg(math.asin(clamp(-dot(R, u), -1, 1)))
  a.up = math.abs(a.phi) <= 90 and 1 or -1
  return a
end

-- Gyro'nun olcegini/isaretini aci farkiyla karsilastirarak ogrenir (drone.lua'daki gibi).
function M.gyroLearn(st, ax, fd, g, dt)
  st.gyro = st.gyro or {}
  local G = st.gyro[ax] or { xy = 0, xx = 0, yy = 0, ok = false, k = nil }
  st.gyro[ax] = G
  local a = clamp(dt / 3, 0, 1)
  G.xy = G.xy + a * (fd * g - G.xy)
  G.xx = G.xx + a * (g * g - G.xx)
  G.yy = G.yy + a * (fd * fd - G.yy)
  if G.yy > 4 and G.xx > 1e-12 then
    local corr = G.xy / math.sqrt(G.xx * G.yy)
    if math.abs(corr) > 0.9 then G.ok, G.k = true, G.xy / G.xx elseif math.abs(corr) < 0.7 then G.ok = false end
  end
  return G
end

-- ---------------------------------------------------------------- kontrol
-- chans: { {role="lift"|"drive"|"air"|"yaw", x=-1..1 (sag +), y=-1..1 (on +), pair=bool}, ... }
-- s: sensor verisi (phi, pitch, roll, up, phiRate, pitchRate, rollRate, yawRate, vz)
-- cmd: fwd, turn, roll, vert (-1..1), ctrl (bool), boost (bool)
--   vert > 0 Space (yukari it), vert < 0 Shift (asagi it); ctrl basiliyken vert burnu kaldirir/indirir
-- donus: out[i] = kanalin istenen hizi (itki yonunde, isaretli RPM)
function M.control(cfg, st, s, cmd, dt, chans)
  local out = {}
  local t = st.t or 0
  if not st.armed then
    for i = 1, #chans do out[i] = 0 end
    st.spin, st.fwd, st.vi, st.pitchSp = 0, 0, 0, 0
    return out
  end
  local maxR = cfg.maxRPM
  st.spin = math.min(1, (st.spin or 0) + dt / math.max(cfg.spinUp, 0.05))

  -- Space / Shift (Ctrl'siz): basili tutuldukca yukari / asagi it. Ctrl basiliyken yukseklik
  -- tutulmaz, Space/Shift burnu kaldirir/indirir (Ctrl tek basina: burun duz)
  local vcmd = clamp(cmd.vert or 0, -1, 1)
  local ctrl = cmd.ctrl and true or false
  local jumping = not ctrl and vcmd > 0 and st.spin >= 1
  local diving = not ctrl and vcmd < 0 and st.spin >= 1
  local pitchWant = ctrl and vcmd * cfg.noseAngle or 0
  st.pitchSp = (st.pitchSp or 0) + clamp(pitchWant - (st.pitchSp or 0), -cfg.noseRate * dt, cfg.noseRate * dt)
  local pe = (s.pitch or 0) - st.pitchSp -- burun hatasi

  local up = s.up or 1

  -- kaldirma: temel hiz + dikey hiz sonumu + denge (her iki durusta ayni formul: fan hep
  -- aracin o tarafini yerden (dunya yukari) uzaklastirir)
  -- Yerden yukseklik tutma (radar + altitude sensor): dikey guc u (-1..1). u > 0 fanlari
  -- hizlandirir; u < 0 fanlari yavaslatir ve takla iticileri araci ASAGI ceker (levitite ile
  -- havada kalan arac kendi kendine yukari suzulmesin)
  local vert = 0 -- takla iticilerinin dikey itisi (dunya yukari +)
  st.holding = cfg.heightHold and s.radar and s.vz ~= nil and not jumping and not diving and not ctrl
    and st.spin >= 1
  local base
  if jumping then
    base = maxR
    vert = cfg.jumpAir
  elseif diving then
    base = 0
    vert = -cfg.diveAir
  elseif st.holding then
    -- radar yeri gormuyorsa (menzil disi / engel) oldugu irtifada kalir
    local vzSp = s.clear and clamp(cfg.kH * (cfg.holdHeight - s.clear), -cfg.holdDescent, cfg.holdClimb) or 0
    local e = vzSp - s.vz
    local u0 = cfg.kpH * e
    -- integral: sadece doymamisken biriktir (windup olmasin)
    local vi = clamp((st.vi or 0) + cfg.kiH * e * dt, -1, 1)
    if math.abs(u0 + vi) < 1 or math.abs(u0 + vi) < math.abs(u0 + (st.vi or 0)) then st.vi = vi end
    local u = clamp(u0 + (st.vi or 0), -1, 1)
    st.u = u
    base = cfg.liftRPM + cfg.holdLift * u
    vert = cfg.holdAir * u
  else
    -- Space/Shift/Ctrl birakilinca yukseklik tutma ogrendigi yerden devam etsin (st.vi korunur)
    if not (jumping or diving or ctrl) then st.vi = 0 end
    st.u = nil
    base = cfg.liftRPM * st.spin
    if s.vz then base = base - cfg.kVz * s.vz end
  end
  local ap = clamp(cfg.kpAtt * pe + cfg.kdAtt * (s.pitchRate or 0), -cfg.attMax, cfg.attMax)
  local ar = clamp(cfg.kpAtt * (s.roll or 0) + cfg.kdAtt * (s.rollRate or 0), -cfg.attMax, cfg.attMax)
  if st.spin < 1 then ap, ar = ap * st.spin, ar * st.spin end

  -- itis: W/S yumusak, A/D donus hizi kontrolu. Sirt ustundeyken govdenin "yukari"si dunyanin
  -- asagisi oldugu icin donus yonu cevrilir: A/D yine yukaridan bakinca sola/saga dondurur.
  local f = clamp(cmd.fwd or 0, -1, 1)
  st.fwd = (st.fwd or 0) + clamp(f - (st.fwd or 0), -cfg.driveRate * dt, cfg.driveRate * dt)
  -- W/S birakilinca: velocity sensor varsa itis pervaneleri araci durdurur
  local brake = 0
  if f == 0 and s.vf then brake = clamp(-cfg.kBrake * s.vf, -cfg.brakeMax, cfg.brakeMax) end
  local driveBase = clamp(st.fwd * (cmd.boost and cfg.boostRPM or cfg.driveRPM) + brake, -maxR, maxR)
  -- yana kayma: donus iticileri (on/arka uclarda, yana iten) varsa durdurur
  local side = s.vs and clamp(-cfg.kSide * s.vs, -maxR, maxR) or 0
  local turn = clamp(cmd.turn or 0, -1, 1)
  local yawErr = turn * cfg.maxYawRate - (s.yawRate or 0)
  local yawBody = clamp(up * (cfg.kYaw * yawErr + cfg.yawFF * turn), -cfg.yawMax, cfg.yawMax)

  -- takla: Q/E govdeye gore takla hizi; birakilinca en yakin duz duruma oturur
  local torque = 0
  local r = clamp(cmd.roll or 0, -1, 1)
  if r ~= 0 then
    torque = cfg.kRoll * (r * cfg.airRollRate - (s.phiRate or 0))
  elseif cfg.autoFlat and s.phi then
    local target = math.abs(s.phi) <= 90 and 0 or (s.phi > 0 and 180 or -180)
    torque = cfg.kpFlat * wrap180(target - s.phi) - cfg.kdFlat * (s.phiRate or 0)
  end
  torque = clamp(torque, -cfg.airMax, cfg.airMax)
  -- ziplarken takla pervaneleri de yukari iter; ama takla (Q/E) onceliklidir
  -- burun dengesi: on/arkadaki takla iticileriyle burun hep yere paralel (duz ve sirt ustu).
  -- Govdenin onu govde-yukari itilince burun duzken yukari, sirt ustundeyken asagi gider.
  local pitchBody = 0
  if cfg.airLevel and s.pitch then
    pitchBody = clamp(-(cfg.kpPitch * pe + cfg.kdPitch * (s.pitchRate or 0)), -cfg.airMax, cfg.airMax) * up
  end
  local airLift = sign(vert) * math.max(0, math.min(math.abs(vert),
    cfg.airMax - math.abs(torque) - math.abs(pitchBody))) * up

  for i, c in ipairs(chans) do
    local v = 0
    if c.role == "lift" then
      -- layer: "alt" / "ust" ayri kanal; o an yere bakan taraf calisir, goge bakan bosta.
      -- (layer yoksa kanal ust ve alt fani birlikte surer)
      local ground = (c.layer == "alt" and up > 0) or (c.layer == "ust" and up < 0)
      if c.layer and not ground then
        v = math.min(cfg.liftIdle, maxR)
      else
        v = clamp(base - ap * (c.y or 0) + ar * (c.x or 0), 0, maxR)
      end
    elseif c.role == "drive" then
      -- sol pervane fazla iterse arac (govdeye gore) saga doner
      v = clamp(driveBase - yawBody * (c.x or 0), -maxR, maxR)
    elseif c.role == "air" then
      -- sol taraf govde-yukari itilirse arac saga (sag taraf asagi) takla atar.
      -- cift (pair): iki itici ayni milde, biri yukari biri asagi iter; sadece takla yapar
      v = clamp((c.pair and 0 or airLift) - torque * (c.x or 0) + pitchBody * (c.y or 0), -cfg.airMax, cfg.airMax)
    elseif c.role == "yaw" then
      -- donus iticisi: + = arac (govdeye gore) saga doner. Uctaki itici yana da iter:
      -- on uc saga itilirse arac saga doner VE saga kayar. side (+ = saga it) yana kaymayi durdurur
      v = clamp(yawBody + side * (c.y or 0), -maxR, maxR)
    end
    out[i] = v
  end
  st.jumping = jumping and "YUKARI" or diving and "ASAGI" or (ctrl and "BURUN") or nil
  return out
end

-- ---------------------------------------------------------------- dosya / cevre birimleri
local function loadTable(path)
  if not fs.exists(path) then return nil end
  local f = fs.open(path, "r"); local t = textutils.unserialize(f.readAll()); f.close()
  return t
end
local function saveTable(path, t)
  pcall(function()
    local f = fs.open(path, "w"); f.write(textutils.serialize(t)); f.close()
  end)
end
-- Varsayilan ayarlar degisince bu sayi artar; eski dosyadaki ayarlar yenileriyle degisir
-- (ogrenilen / tusla ayarlanan liftRPM, gyroK, yawSign korunur)
local CFG_VER = 2
local KEEP = { liftRPM = true, gyroK = true, yawSign = true }
local function loadCfg()
  local c = loadTable(CFG_PATH) or {}
  if c.ver ~= CFG_VER then
    for k, v in pairs(DEFAULTS) do if not KEEP[k] then c[k] = v end end
    c.ver = CFG_VER
  end
  for k, v in pairs(DEFAULTS) do if c[k] == nil then c[k] = v end end
  c.chans = c.chans or {}
  c.pilots = c.pilots or {}
  return c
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
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "modem") and peripheral.call(n, "isWireless") then
      rednet.open(n); return n
    end
  end
  return nil
end

local MOTOR_TYPES = {
  { type = "Create_RotationSpeedController", fn = "setTargetSpeed" },
  { type = "Create_CreativeMotor", fn = "setGeneratedSpeed" },
}
local function motorFn(name)
  for _, m in ipairs(MOTOR_TYPES) do
    if peripheral.hasType(name, m.type) then return m.fn end
  end
  return "setTargetSpeed"
end
local function motorNames()
  local out = {}
  for _, n in ipairs(peripheral.getNames()) do
    for _, m in ipairs(MOTOR_TYPES) do
      if peripheral.hasType(n, m.type) then out[#out + 1] = n; break end
    end
  end
  table.sort(out)
  return out
end
-- Velocity sensor: biri on eksende, biri yan eksende (getAxis ile bulunur)
local function findVel(cfg)
  local F, R = M.vectors(cfg.front)
  cfg.velF, cfg.velS = nil, nil
  local idx = { x = 1, y = 2, z = 3 }
  for _, n in ipairs(namesOfType("velocity_sensor")) do
    local ok, ax = pcall(peripheral.call, n, "getAxis")
    local i = ok and idx[tostring(ax):lower()]
    if i and F[i] ~= 0 and not cfg.velF then cfg.velF = { name = n, sign = F[i] }
    elseif i and R[i] ~= 0 and not cfg.velS then cfg.velS = { name = n, sign = R[i] } end
  end
end
local function setRPM(name, rpm) peripheral.call(name, motorFn(name), round(rpm)) end
-- Radar (Create: Avionics): yerden yukseklik icin. Controller uzerinden gelen adlar baktigi
-- yonu soyler: ship_radar_down_0 / ship_radar_up_0 (gemiye gore)
local function findRadar(cfg)
  cfg.radarDown, cfg.radarUp = nil, nil
  local other = {}
  for _, n in ipairs(namesOfType("radar")) do
    if n:find("_down") and not cfg.radarDown then cfg.radarDown = n
    elseif n:find("_up") and not cfg.radarUp then cfg.radarUp = n
    elseif not (n:find("_fore") or n:find("_aft") or n:find("_port") or n:find("_starboard")) then
      other[#other + 1] = n
    end
  end
  if not cfg.radarDown and other[1] then cfg.radarDown = other[1] end -- adsiz: asagi bakiyor say
end

-- ---------------------------------------------------------------- kurulum
local function ask(prompt, default, anim)
  write(prompt .. (default ~= nil and (" [" .. tostring(default) .. "]") or "") .. ": ")
  local a
  if anim then parallel.waitForAny(function() a = read() end, anim) else a = read() end
  if a == "" and default ~= nil then return tostring(default) end
  return a
end
local function askChoice(prompt, opts, default, anim)
  while true do
    local a = ask(prompt .. " (" .. table.concat(opts, "/") .. ")", default, anim):lower()
    for _, o in ipairs(opts) do if o == a then return o end end
    print("Gecersiz secim.")
  end
end
local function askYes(prompt, default, anim)
  return askChoice(prompt, { "e", "h" }, default and "e" or "h", anim) == "e"
end

local LIFT_POS = {
  { "on-sol", -1, 1 }, { "on-sag", 1, 1 }, { "arka-sol", -1, -1 }, { "arka-sag", 1, -1 },
  { "on", 0, 1 }, { "arka", 0, -1 }, { "sol", -1, 0 }, { "sag", 1, 0 }, { "orta", 0, 0 },
}
local SIDE = { sol = -1, sag = 1, orta = 0 }
local ROLE_NAME = { lift = "kaldirma", drive = "itis", air = "takla", yaw = "donus" }

local function setup()
  term.clear(); term.setCursorPos(1, 1)
  print("=== Hover Arac Kurulum ===")
  local cfg = loadCfg()
  local modem = openModem()
  if not modem then print("UYARI: ender/kablosuz modem yok; cep kumandasi calismaz.") end
  local motors = motorNames()
  for _, m in ipairs(motors) do pcall(setRPM, m, 0) end
  print(#motors .. " hiz kontrolcusu / motor bulundu, hepsi 0 RPM.")

  cfg.gimbal = namesOfType("gimbal_sensor")[1]
  cfg.alt = namesOfType("altitude_sensor")[1]
  if not cfg.gimbal then
    error("Gimbal sensor gerekli (avionics controller'a kabloyla bagli olmali, arac monte edilmis olmali).", 0)
  end
  print("Gimbal : " .. cfg.gimbal)
  print("Irtifa : " .. (cfg.alt or "yok (ziplama sonumu zayif olur)"))
  print("")
  print("Araci monte ettiginiz (assemble) anda ON tarafi")
  print("hangi yone bakiyordu? (F3 ekraninda Facing)")
  cfg.front = askChoice("On yonu", { "north", "south", "east", "west" }, cfg.front or "north")
  findVel(cfg)
  print("Hiz sensoru ileri: " .. (cfg.velF and cfg.velF.name or "YOK") ..
    ", yan: " .. (cfg.velS and cfg.velS.name or "YOK"))
  if not cfg.velF then print("  (ileri eksende velocity sensor yoksa tus birakinca fren yapamaz)") end
  findRadar(cfg)
  print("Radar asagi: " .. (cfg.radarDown or "YOK") .. ", yukari: " .. (cfg.radarUp or "YOK"))
  if cfg.radarDown and not cfg.alt then print("  (yukseklik tutma icin altitude sensor de gerekir)") end
  print("")
  print("Arac YERDE ve DUZ (sirt ustu degil) olmali. Enter...")
  read()

  cfg.chans = {}
  for i, m in ipairs(motors) do
    print("")
    print(("Kanal %d/%d (%s): cevap verene kadar"):format(i, #motors, m))
    print("3 sn donup 1.5 sn duracak, izleyin...")
    local spin = function()
      while true do setRPM(m, 64); sleep(3); setRPM(m, 0); sleep(1.5) end
    end
    print("Ne donuyor?")
    print("  1 = KALDIRMA fani (nozzle'li, ust+alt)")
    print("  2 = ITIS pervanesi (yatay, ileri/geri)")
    print("  3 = TAKLA iticisi (yanda, yukari/asagi iter)")
    print("  4 = DONUS iticisi (bir ucta, yana iter)")
    print("  5 = hicbiri / baska bir sey")
    local what = askChoice("Secim", { "1", "2", "3", "4", "5" }, nil, spin)
    setRPM(m, 0)
    local c
    if what == "1" then
      print("Nerede?")
      for j, p in ipairs(LIFT_POS) do write(j .. "=" .. p[1] .. " ") end
      print("")
      local p
      while true do
        local a = ask("Konum (1-9)", nil, spin)
        p = LIFT_POS[tonumber(a) or 0]
        for _, q in ipairs(LIFT_POS) do if q[1] == a:lower() then p = q end end
        if p then break end
        print("Kosenin numarasini yazin (ornek: 1 = on-sol). alt/ust bir sonraki soruda.")
      end
      setRPM(m, 0)
      c = { name = m, role = "lift", x = p[2], y = p[3], label = p[1] }
      print("Bu kanal hangi fani donduruyor? (arac DUZ dururken)")
      print("  alt = sadece alttaki, ust = sadece ustteki, ikisi = ikisi birden")
      local layer = askChoice("Fan", { "alt", "ust", "ikisi" }, "ikisi", spin)
      setRPM(m, 0)
      if layer ~= "ikisi" then c.layer = layer; c.label = p[1] .. " " .. layer end
      print("Nozzle'lardan hava DISARI mi cikiyor? (partikuller")
      print("nozzle'dan uzaklasiyor; iceri cekiyorsa 'h')")
      c.dir = askYes("Disari", true, spin) and 1 or -1
    elseif what == "2" then
      local side = askChoice("Hangi tarafta?", { "sol", "sag", "orta" }, nil, spin)
      setRPM(m, 0)
      c = { name = m, role = "drive", x = SIDE[side], label = side }
      print("Pervane araci ILERI mi itiyor? (hava arkaya akiyor)")
      print("Emin degilseniz 'e'; W geri goturse: hover cevir itis")
      c.dir = askYes("Ileri", true, spin) and 1 or -1
    elseif what == "3" then
      print("Bu kanal iki iticiyi birlikte mi donduruyor?")
      print("(sol ve sag ayni milde, biri yukari biri asagi)")
      if askYes("Cift", false, spin) then
        setRPM(m, 0)
        local side = askChoice("Hangi taraftaki YUKARI itiyor?", { "sol", "sag" }, nil, spin)
        -- sol yukari = sol tek iticinin + yonu gibi
        c = { name = m, role = "air", x = -1, pair = true, label = "cift", dir = side == "sol" and 1 or -1 }
      else
        setRPM(m, 0)
        print("Nerede?")
        for j = 1, 8 do write(j .. "=" .. LIFT_POS[j][1] .. " ") end
        print("")
        local p
        while true do
          local a = ask("Konum (1-8)", nil, spin)
          p = LIFT_POS[tonumber(a) or 0]
          for _, q in ipairs(LIFT_POS) do if q[1] == a:lower() then p = q end end
          if p and p[1] ~= "orta" then break end
          print("Numarasini yazin (ornek: 1 = on-sol, 7 = sol).")
        end
        setRPM(m, 0)
        c = { name = m, role = "air", x = p[2], y = p[3], label = p[1] }
        print("Itici aracin o tarafini YUKARI mi itiyor?")
        print("(hava asagi akiyor). Emin degilseniz 'e';")
        print("havada Q/E ters donerse: hover cevir takla")
        c.dir = askYes("Yukari", true, spin) and 1 or -1
      end
    elseif what == "4" then
      local end_ = askChoice("Hangi ucta?", { "on", "arka" }, nil, spin)
      setRPM(m, 0)
      print("Itici o ucu SAGA mi itiyor? (hava sola akiyor)")
      local right = askYes("Saga", true, spin)
      -- on uc saga itilirse arac saga doner; arka uc saga itilirse sola
      local d = right and 1 or -1
      if end_ == "arka" then d = -d end
      c = { name = m, role = "yaw", x = 0, y = end_ == "on" and 1 or -1, label = end_, dir = d }
    end
    setRPM(m, 0)
    if c then
      cfg.chans[#cfg.chans + 1] = c
      print("  -> " .. ROLE_NAME[c.role] .. " / " .. c.label)
    end
  end

  print("")
  local ids = ask("Kumanda cep bilgisayari ID'leri (virgulle, bos=herkes)", "")
  cfg.pilots = {}
  for id in ids:gmatch("%d+") do cfg.pilots[#cfg.pilots + 1] = tonumber(id) end
  cfg.name = ask("Arac adi", cfg.name or ("hover" .. os.getComputerID()))

  local n = { lift = 0, drive = 0, air = 0, yaw = 0 }
  local layers = {}
  for _, c in ipairs(cfg.chans) do if c.role == "lift" then layers[c.layer or "ikisi"] = true end end
  if layers.alt and not (layers.ust or layers.ikisi) then print("Not: sadece alt fanlar var; sirt ustu kalkamaz.") end
  if layers.ust and not (layers.alt or layers.ikisi) then print("UYARI: sadece ust fanlar var; duzken kalkamaz.") end
  local sides = {}
  for _, c in ipairs(cfg.chans) do
    n[c.role] = n[c.role] + 1
    if c.role == "drive" and c.x ~= 0 then sides[c.x] = true end
    if c.role == "air" then
      if c.pair then sides.l, sides.r = true, true elseif c.x < 0 then sides.l = true elseif c.x > 0 then sides.r = true end
    end
  end
  print(("Kaldirma %d, itis %d, takla %d, donus %d kanal."):format(n.lift, n.drive, n.air, n.yaw))
  if n.lift == 0 then print("UYARI: kaldirma fani yok, arac yerden kalkmaz.") end
  if n.drive == 0 then print("UYARI: itis pervanesi yok, W/S calismaz.") end
  if n.yaw == 0 and not (sides[-1] and sides[1]) then
    print("Not: A/D donmez: sol+sag itis ya da donus iticisi gerekir.")
  end
  if not (sides.l and sides.r) then print("Not: sol+sag takla iticisi yok: havada Q/E calismaz.") end
  saveTable(CFG_PATH, cfg)
  saveTable(STATE_PATH, { armed = false })
  print("Kaydedildi. 'hover' ile baslatin.")
end

-- ---------------------------------------------------------------- surus
local function drive()
  local cfg = loadCfg()
  if not cfg.gimbal or #cfg.chans == 0 then error("Once 'hover setup' calistirin.", 0) end
  local modem = openModem()
  local F, R = M.vectors(cfg.front)
  local gimbal = peripheral.wrap(cfg.gimbal)
  local altS = cfg.alt and peripheral.wrap(cfg.alt)
  findVel(cfg) -- sonradan eklenen sensorler icin kurulumu tekrarlamak gerekmesin
  findRadar(cfg)
  local radarDown = cfg.radarDown and peripheral.wrap(cfg.radarDown)
  local radarUp = cfg.radarUp and peripheral.wrap(cfg.radarUp)
  local velF = cfg.velF and peripheral.wrap(cfg.velF.name)
  local velS = cfg.velS and peripheral.wrap(cfg.velS.name)
  if not gimbal then error("Gimbal sensore ulasilamiyor (avionics controller / kablo?)", 0) end
  local rt = {}
  for i, c in ipairs(cfg.chans) do
    local p = peripheral.wrap(c.name)
    rt[i] = p and p[motorFn(c.name)] or nil
    if not rt[i] then print("UYARI: kanal yok: " .. c.name) end
  end

  local st = { armed = false, t = 0 }
  local s = {} -- sensor verisi
  local msg = ""
  local saved = loadTable(STATE_PATH)
  if saved and saved.armed then
    -- havadayken yeniden baslatildi: fanlari bekletmeden ac
    st.armed, st.spin = true, 1
    msg = "Yeniden baslatildi"
  end
  local function saveState() saveTable(STATE_PATH, { armed = st.armed }) end

  local held, remote, killAt = {}, nil, -10
  local KEYMAP = {
    [keys.w] = { "fwd", 1 }, [keys.s] = { "fwd", -1 },
    [keys.d] = { "turn", 1 }, [keys.a] = { "turn", -1 },
    [keys.e] = { "roll", 1 }, [keys.q] = { "roll", -1 },
    [keys.space] = { "vert", 1 }, [keys.leftShift] = { "vert", -1 },
    [keys.leftCtrl] = { "ctrl", true }, [keys.leftAlt] = { "boost", true },
  }
  local ACTKEYS = { [keys.t] = "arm", [keys.k] = "kill", [keys.r] = "liftUp", [keys.f] = "liftDown" }
  local function allowed(id)
    if #cfg.pilots == 0 then return true end
    for _, p in ipairs(cfg.pilots) do if p == id then return true end end
    return false
  end
  local function action(a)
    if a == "arm" then
      st.armed = not st.armed
      msg = st.armed and "Fanlar aciliyor" or "Kapatildi"
      if not st.armed then saveTable(CFG_PATH, cfg) end -- ogrenilen gyro olcegi, kaldirma hizi
      saveState()
    elseif a == "kill" then
      if now() - killAt < 1.5 then
        st.armed = false; msg = "ACIL DURDURMA"; saveState()
      else
        killAt = now(); msg = "Acil durdurma icin K'ye tekrar basin"
      end
    elseif (a == "liftUp" or a == "liftDown") and cfg.heightHold and s.radar then
      -- yukseklik tutma acikken R/F hedef yuksekligi degistirir
      local d = a == "liftUp" and cfg.holdStep or -cfg.holdStep
      cfg.holdHeight = clamp(cfg.holdHeight + d, 1, 50)
      msg = "Hedef yukseklik " .. cfg.holdHeight
      if not st.armed then saveTable(CFG_PATH, cfg) end
    elseif a == "liftUp" or a == "liftDown" then
      local d = a == "liftUp" and cfg.liftStep or -cfg.liftStep
      cfg.liftRPM = clamp(cfg.liftRPM + d, cfg.liftMin, cfg.maxRPM)
      msg = "Kaldirma " .. cfg.liftRPM .. " RPM"
      if not st.armed then saveTable(CFG_PATH, cfg) end
    end
  end

  local function inputLoop()
    while true do
      local e, a, b, c = os.pullEventRaw()
      if e == "terminate" then
        if st.armed then msg = "Calisirken kapatilamaz; once T" else return end
      elseif e == "key" and not b then
        if KEYMAP[a] then held[a] = true elseif ACTKEYS[a] then action(ACTKEYS[a]) end
      elseif e == "key_up" then
        held[a] = nil
      elseif e == "rednet_message" and c == PROTO and type(b) == "table" and allowed(a) then
        if b.t == "find" then
          rednet.send(a, { t = "here", name = cfg.name }, PROTO)
        elseif b.t == "cmd" then
          remote = { fwd = b.fwd, turn = b.turn, roll = b.roll, vert = b.vert, ctrl = b.ctrl, boost = b.boost,
            at = now(), id = a }
        elseif b.t == "act" and type(b.a) == "string" then
          action(b.a)
        end
      end
    end
  end

  local function currentCmd()
    local cmd = { fwd = 0, turn = 0, roll = 0, vert = 0, ctrl = false, boost = false }
    local any = false
    for k in pairs(held) do
      local m = KEYMAP[k]; any = true
      if m[2] == true then cmd[m[1]] = true else cmd[m[1]] = cmd[m[1]] + m[2] end
    end
    if not any and remote and now() - remote.at < 0.6 then
      cmd.fwd, cmd.turn, cmd.roll = tonumber(remote.fwd) or 0, tonumber(remote.turn) or 0, tonumber(remote.roll) or 0
      cmd.vert = tonumber(remote.vert) or 0
      cmd.ctrl, cmd.boost = remote.ctrl == true, remote.boost == true
    end
    cmd.fwd, cmd.turn, cmd.roll = clamp(cmd.fwd, -1, 1), clamp(cmd.turn, -1, 1), clamp(cmd.roll, -1, 1)
    cmd.vert = clamp(cmd.vert, -1, 1)
    return cmd
  end

  -- sensorler ve bir onceki karenin motor yazmalari AYNI tick'te (paralel) calisir
  local prev, lastRpm = nil, {}
  local function read(extra)
    local g, w, vz, vf, vs, alt, ct
    -- o an dunyada ASAGI bakan radar (sirt ustundeyken govdenin ustundeki)
    local rd = (s.up or 1) < 0 and radarUp or radarDown
    local jobs = {
      function() local ok, v = pcall(gimbal.getGravity); if ok then g = v end end,
      function() local ok, v = pcall(gimbal.getAngularRates); if ok then w = v end end,
    }
    if altS then jobs[#jobs + 1] = function() local ok, v = pcall(altS.getVerticalSpeed); if ok then vz = v end end end
    if rd and altS then
      jobs[#jobs + 1] = function() local ok, v = pcall(altS.getHeight); if ok then alt = v end end
      jobs[#jobs + 1] = function() local ok, v = pcall(rd.getContact); if ok then ct = v or false end end
    end
    if velF then jobs[#jobs + 1] = function() local ok, v = pcall(velF.getVelocity); if ok then vf = v end end end
    if velS then jobs[#jobs + 1] = function() local ok, v = pcall(velS.getVelocity); if ok then vs = v end end end
    for _, j in ipairs(extra) do jobs[#jobs + 1] = j end
    parallel.waitForAll(table.unpack(jobs))
    return g, w, vz, vf, vs, alt, ct, rd
  end
  local function vec(v)
    if type(v) ~= "table" then return nil end
    local x, y, z = v[1] or v.x, v[2] or v.y, v[3] or v.z
    if type(x) == "number" and type(y) == "number" and type(z) == "number" then return { x, y, z } end
    return nil
  end

  local lastGood = now()
  local radarSeen = {}
  local function step(dt, jobs)
    local g, w, vz, vf, vs, alt, ct, rd = read(jobs)
    g, w = vec(g), vec(w)
    local a = g and M.attitude(g, F, R)
    if a then
      lastGood = now()
      -- aci farki (suzulmus)
      local k = clamp(dt / 0.12, 0, 1)
      if prev then
        local dPhi = wrap180(a.phi - prev.phi) / dt
        local dP = (a.pitch - prev.pitch) / dt
        local dR = (a.roll - prev.roll) / dt
        s.phiRate = (s.phiRate or 0) + k * (dPhi - (s.phiRate or 0))
        s.pitchRate = (s.pitchRate or 0) + k * (dP - (s.pitchRate or 0))
        s.rollRate = (s.rollRate or 0) + k * (dR - (s.rollRate or 0))
        if w then
          -- gyro olcegini ogren (on eksen etrafinda takla, sag eksen etrafinda burun)
          local G1 = M.gyroLearn(st, "phi", dPhi, dot(w, F), dt)
          local G2 = M.gyroLearn(st, "pitch", dP * a.up, dot(w, R), dt)
          local G = (G1.ok and G1) or (G2.ok and G2)
          if G and G.k then cfg.gyroK = cfg.gyroK + clamp(dt, 0, 1) * (G.k - cfg.gyroK) end
        end
      end
      prev = a
      s.phi, s.pitch, s.roll, s.up, s.u = a.phi, a.pitch, a.roll, a.up, a.u
      s.yawRate = w and (-cfg.gyroK * dot(w, a.u) * cfg.yawSign) or 0
    elseif now() - lastGood > 1 then
      -- gimbal okunamiyor: dengeyi birak, sadece temel kaldirma
      s.pitch, s.roll, s.pitchRate, s.rollRate, s.phiRate, s.yawRate = 0, 0, 0, 0, 0, 0
      msg = "Gimbal okunamiyor!"
    end
    s.vz = type(vz) == "number" and vz or nil
    s.vf = type(vf) == "number" and vf * cfg.velF.sign or nil
    s.vs = type(vs) == "number" and vs * cfg.velS.sign or nil
    -- yerden yukseklik: radar saniyede 2 kez olcer. Yeni olcum geldiginde zeminin irtifasi
    -- (altitude sensor - mesafe) saklanir; aradaki karelerde yukseklik = irtifa - zemin.
    s.radar = (rd ~= nil and altS ~= nil) or nil
    if type(alt) == "number" then
      local hit = type(ct) == "table" and type(ct.distance) == "number" and ct.kind ~= "obstructed"
      if hit then
        if ct.distance ~= radarSeen.d or rd ~= radarSeen.rd then
          local cosT = s.u and math.abs(dot(UP, s.u)) or 1
          radarSeen.ground = alt - ct.distance * math.max(cosT, 0.3)
          radarSeen.d, radarSeen.rd = ct.distance, rd
        end
        radarSeen.at = now()
      elseif ct ~= nil then
        radarSeen.d = nil
      end
      if radarSeen.ground and now() - (radarSeen.at or -10) < 1.5 then
        s.clear = alt - radarSeen.ground
      else
        s.clear = nil
      end
      s.obstructed = type(ct) == "table" and ct.kind == "obstructed"
    else
      s.clear = nil
    end
  end

  local function outputs(out)
    local jobs = {}
    for i, c in ipairs(cfg.chans) do
      local rpm = clamp(round((out[i] or 0) * (c.dir or 1)), -cfg.maxRPM, cfg.maxRPM)
      if rt[i] and rpm ~= lastRpm[i] then
        lastRpm[i] = rpm
        local f = rt[i]
        jobs[#jobs + 1] = function() if not pcall(f, rpm) then lastRpm[i] = nil end end
      end
    end
    return jobs
  end

  -- Ekran silinmeden satir satir yazilir (term.clear her karede ekrani titretiyordu)
  local drawn = 0
  local function draw(out, cmd)
    local W, H = term.getSize()
    local lines = {}
    local function print(t) lines[#lines + 1] = t end
    print(cfg.name .. "  " .. (st.armed and "[CALISIYOR]" or "[KAPALI]") ..
      ((s.up or 1) < 0 and "  SIRT USTU" or ""))
    print(string.format("Takla %+4.0f  Burun %+3.0f  Yatis %+3.0f", s.phi or 0, s.pitch or 0, s.roll or 0))
    local function f1(v) return v and string.format("%+.1f", v) or "-" end
    print(string.format("Donus %+4.0f d/s  Vz %s  Ileri %s  Yan %s", s.yawRate or 0, f1(s.vz), f1(s.vf), f1(s.vs)))
    print(string.format("Kaldirma %d RPM%s", cfg.liftRPM, st.jumping and ("  " .. st.jumping) or ""))
    if s.radar then
      print(string.format("Yerden %s  hedef %.1f  %s", s.clear and string.format("%.1f", s.clear) or
        (s.obstructed and "radar ENGELLI" or "?"), cfg.holdHeight,
        st.holding and string.format("guc %+.2f", st.u or 0) or "(tutma kapali)"))
    end
    for i, c in ipairs(cfg.chans) do
      print(string.format(" %-8s %-8s %+4d", ROLE_NAME[c.role], c.label, round(out[i] or 0)))
    end
    print("")
    print("T calistir  W/S ileri  A/D don  Q/E takla")
    print("Space/Shift yukari/asagi  Ctrl+.. burun  Alt turbo")
    print("R/F yukseklik +/-  K K acil")
    if msg ~= "" then print("> " .. msg) end
    for i = 1, math.max(#lines, drawn) do
      if i > H then break end
      term.setCursorPos(1, i); term.clearLine()
      if lines[i] then term.write(lines[i]:sub(1, W)) end
    end
    drawn = #lines
  end

  local function controlLoop()
    local jobs, last, frame = {}, now(), 0
    local errAt, drawAt = 0, -1
    term.clear()
    while true do
      local t = now()
      local dt = clamp(t - last, 0.02, 0.25)
      last = t
      local ok, err = pcall(function()
        step(dt, jobs)
        st.t = t
        local cmd = currentCmd()
        local out = M.control(cfg, st, s, cmd, dt, cfg.chans)
        jobs = outputs(out)
        frame = frame + 1
        if t - drawAt >= 0.25 then
          drawAt = t
          draw(out, cmd)
          if modem and remote and now() - remote.at < 3 then
            rednet.send(remote.id, { t = "tel", armed = st.armed, up = s.up, phi = s.phi, pitch = s.pitch,
              lift = cfg.liftRPM, vz = s.vz, clear = s.clear, hold = s.radar and cfg.heightHold and cfg.holdHeight or nil, jumping = st.jumping, msg = msg }, PROTO)
          end
        end
      end)
      if not ok then
        jobs = {}
        if t - errAt > 2 then
          errAt = t
          msg = "Hata: " .. tostring(err)
          pcall(function() local f = fs.open("/hover.err", "a"); f.writeLine(tostring(err)); f.close() end)
        end
        sleep(0.05)
      end
      -- Sensor/motor cagrilari bazi surumlerde beklemeden (yield etmeden) donuyor; o zaman
      -- dongu hic durmadan donup "Too long without yielding" hatasi veriyordu. Her kare en az
      -- 1 tick (0.05 sn) surer.
      if now() - t < 0.04 then sleep(0.05) end
    end
  end

  parallel.waitForAny(inputLoop, controlLoop)
  for i, f in pairs(rt) do pcall(f, 0) end
  st.armed = false; saveState(); saveTable(CFG_PATH, cfg)
  term.clear(); term.setCursorPos(1, 1)
  print("Hover kapatildi.")
end

-- ---------------------------------------------------------------- komutlar
local function tuneCmd(key, val)
  local cfg = loadCfg()
  if not key then
    local ks = {}
    for k in pairs(DEFAULTS) do ks[#ks + 1] = k end
    table.sort(ks)
    for _, k in ipairs(ks) do print(k .. " = " .. tostring(cfg[k])) end
    return
  end
  if DEFAULTS[key] == nil then error("Boyle bir ayar yok: " .. key, 0) end
  if val == "varsayilan" then cfg[key] = DEFAULTS[key]
  elseif type(DEFAULTS[key]) == "boolean" then cfg[key] = (val == "true" or val == "e" or val == "1")
  else cfg[key] = tonumber(val) or error("Sayi girin", 0) end
  saveTable(CFG_PATH, cfg)
  print(key .. " = " .. tostring(cfg[key]))
end

local function flipCmd(what)
  local cfg = loadCfg()
  local role = ({ kaldir = "lift", kaldirma = "lift", itis = "drive", takla = "air", donus = "yaw" })[what or ""]
  local n = 0
  for _, c in ipairs(cfg.chans) do
    if (role and c.role == role) or c.name == what then c.dir = -(c.dir or 1); n = n + 1 end
  end
  if n == 0 then error("Kullanim: hover cevir <kaldir|itis|takla|donus|kanal adi>", 0) end
  saveTable(CFG_PATH, cfg)
  print(n .. " kanalin yonu cevrildi.")
end

M.run = function()
  if args[1] == "setup" then setup()
  elseif args[1] == "ayar" then tuneCmd(args[2], args[3])
  elseif args[1] == "cevir" then flipCmd(args[2])
  else drive() end
end

if not HOVER_TEST then M.run() end
return M
