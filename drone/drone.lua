-- Kargo Drone - ucus bilgisayari
-- CC:Tweaked + Create Aeronautics (Simulated) + Create: Avionics
--
-- Kullanim:
--   drone setup   -> sensorleri bulur, motor/swivel/pod'lari tek tek test edip koselere esler
--   drone         -> ucus programi (klavye veya cep kumandasi ile)
--
-- 4 kose: fl=on-sol fr=on-sag bl=arka-sol br=arka-sag
-- Her kosede: "egim" motoru -> kanadi (pervaneyi) eger. Swivel bearing varsa aci ondan
--             okunur, yoksa motorun ne kadar dondugunden hesaplanir.
--             "hiz" motoru  -> propeller bearing (itki)
-- Hiz motoru kanadin uzerindeyse avionics controller onu goremez;
-- o zaman yanina kucuk bir bilgisayar (pod.lua) konur ve hiz komutu ender modemle gider.
--   drone sifirla -> kanatlar zamanla kayarsa elle duzeltip sifirlamak icin
--   drone konum   -> dronun dunyadaki konumunu okuyabiliyor mu? (cagirma icin gerekli)
--   drone ev      -> su anki yeri ev olarak kaydet (H: eve don)
--   drone ayar    -> ayarlari listele / degistir (drone ayar kdAtt 2)
--   drone engel   -> optik sensorlerin yonunu ayarla (yerden mesafe, engelden kacis)
--   drone tara    -> geo scanner denemesi (drone tara sifirla: dunya/plot sonucunu unut)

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
  maxClimb = 3, maxDescent = 1.5, -- m/s
  vAccel = 2,       -- dikey hiz hedefi en fazla bu hizla degisir (m/s^2): yumusak
  kAlt = 0.4,       -- irtifa hatasi -> dikey hiz hedefi
  kpVz = 14, kiVz = 2, iMax = 200, -- dikey hiz -> RPM
  minLift = 0.6,    -- havadayken toplam itki hover'in bu oranindan asla dusmez (motor kapanmaz)
  propFloor = 0.35, -- tek pervane hover'in bu oranindan asagi inmez
  liftRate = 40,    -- kalkista pervanelerin hizlanma hizi (RPM/sn, hover 100 icin)
  liftLevelTime = 2, -- yamacta kalkis: yerden kesildikten sonra govde bu surede (sn) duzlesir
  tipAbort = 45,    -- yerdeyken govde kalkis anindaki egiminden bu kadar (derece) saparsa motorlar kesilir
  kpAtt = 0.5, kdAtt = 2, kiAtt = 0.2, -- denge kazanci (hover 100 RPM icin, RPM / derece)
  iAttMax = 60,     -- dengesiz yuk (kargo bir kenarda) icin kalici duzeltme siniri (RPM)
  trimP = 0, trimR = 0, -- agirlik dengesizligi icin ogrenilen on/arka, sag/sol RPM farki (hover 100 icin)
  levelBody = true, -- govde hep duz kalir, sadece kanatlar egilir (kargo dokulmesin)
  levelTol = 3, levelMax = 10,     -- govde bu kadar egilirse (derece) kanat egimi azaltilir / durur
  maxAtt = 15, attPerTilt = 0.6,   -- levelBody=false ise: egilmeyen eksende govdeyi egerek hareket
  maxSpeed = 10, kVel = 3, maxTilt = 20, -- yatay hiz (m/s), pervane egimi siniri (derece)
  dragK = 0,        -- hizi korumak icin gereken kanat egimi (derece / m/s); ucarken ogrenilir
  accel = 3,        -- yatay hizlanma siniri (m/s^2): yumusak kalkis/durus
  tiltRate = 8,     -- kanatlar birlikte (ileri/geri) en fazla bu hizla egilir (derece/sn)
  yawTiltRate = 30, -- donus icin ters egilme hizi (derece/sn)
  -- kanat egiminin govdeyi devirme etkisini ogrenme hizi / siniri. Yavas olmali: kanat
  -- egikken bu ogrenme ikinci bir integral gibi calisir (etkisi egimin karesiyle buyur);
  -- 0.2 iken hizli seyirde govdeyi besik gibi sallandiriyordu
  kffRate = 0.02, ffMax = 10,
  maxYawRate = 45, kYaw = 0.4, yawSign = 1,
  maxTiltRPM = 24, tiltDeadband = 0.4,
  landSpeed = 0.8,
  cruiseHeight = 20, autoArrive = 4, autoLand = true, -- nav table otopilotu
  -- cagirma / eve donus (uzak yol)
  cruiseSpeed = 40,     -- en yuksek seyir hizi (m/s)
  cruiseTilt = 35,      -- seyirde kanatlarin en fazla egimi (derece)
  travelHeight = 40,    -- baslangic ve hedefin yuksek olanindan bu kadar yukarida ucar
  travelAltMin = -1000, -- seyir irtifasi en az bu olsun (dagliksa ornek 150)
  travelClearance = 10, -- kalkista once bu kadar dik yuksel, sonra yukselirken yola cik
  travelClimb = 5,      -- yolculukta tirmanma hizi (m/s)
  callOffset = 5,       -- cagirana bu kadar blok uzaga iner (ustune degil)
  descendDist = 15,     -- hedefe bu kadar kala alcalmaya baslar
  travelBrake = 2.5,    -- yolculukta fren (m/s^2): durabilecegi en son anda yavaslar
  travelYawRate = 20,   -- yolculukta en fazla donus hizi (derece/sn)
  travelDescent = 3,    -- hedefin ustunde alcalma hizi (m/s), son 6 blok yavas
  arriveDist = 6,       -- hedefe bu kadar yaklasinca varmis sayilir
  -- takip ("pesime"): oyuncunun yaninda havada bekler, inis komutu gelene kadar inmez
  followHeight = 8,     -- oyuncunun bu kadar blok ustunde
  followDist = 6,       -- oyuncudan bu kadar blok uzakta (yatay)
  followArrive = 3,     -- takip noktasina bu kadar yaklasinca durur
  followFar = 48,       -- bundan uzaktaysa seyir irtifasinda yaklasir
  followTimeout = 15,   -- bu kadar sn oyuncunun konumu gelmezse oldugu yerde bekler
  useNavHeading = true, -- yon icin navigation table getHeading kullan
  -- optik sensor (Create Aeronautics Optical Sensor): yerden mesafe ve engelden kacis
  groundMin = 5,        -- asagi bakan sensor yeri bundan yakin gorurse yukselir (blok)
  obstDist = 8,         -- hareket yonundeki engele bundan fazla yaklasmaz (blok)
  obstBrake = 2,        -- engel icin fren hesabi (m/s^2); kucuk = daha erken yavaslar
  obstClimb = 10,       -- engel gorunce hedef irtifa bu kadar yukari kayar (gorundukce)
  obstSpeedCap = true,  -- engel gorunmese de sensorun menzilinde durabilecegi hizi asma
  -- Advanced Peripherals geo scanner (deneme): gemide dunyayi gorurse optik sensor gibi kullanilir
  useGeo = true,        -- geo scanner varsa kullan
  geoRadius = 8,        -- tarama yaricapi (8'den buyugu enerji ister, en fazla 16)
  geoBelow = 0,         -- tarayicinin altinda drone'un kac blogu var (yer mesafesinden dusulur)
  geoFoot = 1,          -- yer mesafesi icin tarayicinin altindaki kare (1 = 3x3 blok)
  geoWide = 2,          -- engel icin hareket yonunde koridor yarim genisligi (blok)
  geoUp = 2,            -- engel icin tarayicinin bu kadar ustune kadar bakilir
  winchRPM = 32,
}

-- ---------------------------------------------------------------- yardimcilar
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function round(v) return v >= 0 and math.floor(v + 0.5) or -math.floor(-v + 0.5) end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function sign(v) return v < 0 and -1 or 1 end
-- Oyun zamani (tick sayaci): sunucu yavaslasa da fizik hesabi (dt) dogru kalir
local function now() return os.clock() end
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
      local axis = c.tiltMotor and c.axis or nil
      L[#L + 1] = { key = k, x = CORNERS[k].x, y = CORNERS[k].y, axis = axis }
      if axis == "f" then L.tiltF = true elseif axis == "s" then L.tiltS = true end
    end
  end
  return L
end

-- ---------------------------------------------------------------- kontrol
-- Gimbal'in acisal hiz olcumu (gyro) burun/yatis hizini gecikmesiz verir; aciyi iki kare
-- arasinda farklayip suzmek ~0.15 sn gecikir ve sonumlemeyi zayiflatir. Ama gyro'nun
-- ekseni/isareti/birimi bilinmiyor: ucarken aci farkiyla karsilastirilir, tutarsa (yuksek
-- korelasyon) olcegiyle birlikte kullanilir, tutmazsa eski yontem.
function M.gyroCheck(st, ax, fd, g, dt)
  st.gyro = st.gyro or {}
  local G = st.gyro[ax] or { xy = 0, xx = 0, yy = 0, ok = false, k = 1 }
  st.gyro[ax] = G
  local a = clamp(dt / 3, 0, 1)
  G.xy = G.xy + a * (fd * g - G.xy)
  G.xx = G.xx + a * (g * g - G.xx)
  G.yy = G.yy + a * (fd * fd - G.yy)
  if G.yy > 1 and G.xx > 1e-9 then -- yeterince hareket var (~1 derece/sn)
    local corr = G.xy / math.sqrt(G.xx * G.yy)
    G.k = G.xy / G.xx
    if math.abs(corr) > 0.9 then G.ok = true elseif math.abs(corr) < 0.7 then G.ok = false end
  end
  return G
end

-- s: sensor verisi, cmd: {fwd, side, up, yaw} (-1..1), st: kalici durum
-- donus: out.rpm[k] (itki RPM, isaretsiz), out.tilt[k] (derece; + = ileri/saga iter)
function M.control(cfg, st, s, cmd, dt, L)
  local out = { rpm = {}, tilt = {} }
  if not st.armed then
    for _, c in ipairs(L) do out.rpm[c.key] = 0; out.tilt[c.key] = 0 end
    st.iz, st.altHold, st.prevPitch, st.vfSp, st.vsSp, st.ip, st.ir = 0, nil, nil, 0, 0, nil, nil
    st.vzSp, st.coll, st.spinUp, st.groundAlt, st.takeoff = 0, 0, true, nil, true
    st.landFastTo, st.att0, st.liftT, st.levelB = nil, nil, nil, 1
    st.tilt, st.tc, st.auth, st.leanF, st.accF, st.prevVf = {}, nil, 1, nil, 0, nil
    return out
  end
  st.iz = st.iz or 0
  st.fdP, st.fdR = st.fdP or 0, st.fdR or 0
  if st.prevPitch and dt > 0 then
    local fdP, fdR = (s.pitch - st.prevPitch) / dt, (s.roll - st.prevRoll) / dt
    local a = clamp(dt / 0.15, 0, 1)
    st.fdP = st.fdP + a * (fdP - st.fdP)
    st.fdR = st.fdR + a * (fdR - st.fdR)
    -- gyro'yu ayni aralikla karsilastir (iki olcumun ortalamasi)
    if s.gp and st.prevGp then M.gyroCheck(st, "p", fdP, (s.gp + st.prevGp) / 2, dt) end
    if s.gr and st.prevGr then M.gyroCheck(st, "r", fdR, (s.gr + st.prevGr) / 2, dt) end
  end
  st.prevPitch, st.prevRoll, st.prevGp, st.prevGr = s.pitch, s.roll, s.gp, s.gr
  local gp, gr = st.gyro and st.gyro.p, st.gyro and st.gyro.r
  st.pitchRate = (gp and gp.ok and s.gp) and s.gp * gp.k or st.fdP
  st.rollRate = (gr and gr.ok and s.gr) and s.gr * gr.k or st.fdR
  st.gyroUsed = (gp and gp.ok or false) or (gr and gr.ok or false)

  -- dikey: irtifa tut / tirman / in
  local vzTarget
  if st.mode == "land" then
    vzTarget = -cfg.landSpeed
    if st.landFastTo and s.alt > st.landFastTo then
      vzTarget = -cfg.travelDescent
      st.landT, st.landStill = 0, 0 -- hizli inerken yere inmis sayilmaz
    end
  elseif cmd.up ~= 0 then
    vzTarget = cmd.up > 0 and cmd.up * cfg.maxClimb or cmd.up * cfg.maxDescent
    st.altHold = nil
  else
    if not st.altHold then st.altHold = s.alt + s.vz * 0.5 end
    vzTarget = clamp(cfg.kAlt * (st.altHold - s.alt), -(cmd.descent or cfg.maxDescent), cmd.climb or cfg.maxClimb)
  end
  local vstep = cfg.vAccel * dt
  st.vzSp = (st.vzSp or 0) + clamp(vzTarget - (st.vzSp or 0), -vstep, vstep)
  local vzSp = st.vzSp
  -- hoverEst: su an asili kalmak icin gereken tahmini RPM (integral ile surekli duzelir)
  local hoverEst = math.max(cfg.hoverRPM + st.iz, 1)
  -- kazanclar GERCEK hover RPM'ine oranlanir (kayitli deger eskiyse, ornegin disli
  -- degistiyse, kontrol zayif kalip drone devrilmesin)
  local sc = math.max(hoverEst, 20) / 100
  local izLo, izHi = -0.9 * cfg.hoverRPM, cfg.maxRPM - cfg.hoverRPM
  local ez = vzSp - s.vz
  -- alcalirken pervaneler hover'in minLift oranindan asagi inmez: motor kapanip acilmaz,
  -- drone yavasca suzulur
  local pTerm = math.max(cfg.kpVz * sc * ez, -(1 - cfg.minLift) * hoverEst)
  -- kalkis: drone yerden kesilene kadar hover tahmini hizli artar (ilk ucusta hover bilinmiyor)
  st.groundAlt = st.groundAlt or s.alt
  if st.takeoff ~= false and s.alt > st.groundAlt + 0.5 then st.takeoff = false end
  local onGround = st.takeoff ~= false
  -- Yamacta kalkis: yerdeyken govdeyi duzeltmeye calismak (alcak taraftaki pervaneler hizli)
  -- drone'u yukari kenarinin ustunde dondurur, denge integrali de birikir; yerden kesilince
  -- karsi tarafa savrulup ters donuyordu. Yerdeyken hedef = kalkis anindaki egim (pervaneler
  -- esit iter); yerden kesilince govde liftLevelTime icinde yavasca duzlesir.
  if onGround and not st.att0 then
    st.att0 = { p = clamp(s.pitch, -35, 35), r = clamp(s.roll, -35, 35) }
  end
  local lb = 1
  if st.att0 then
    st.liftT = onGround and 0 or (st.liftT or 0) + dt
    lb = clamp(st.liftT / math.max(cfg.liftLevelTime, 0.1), 0, 1)
    -- yerdeyken devriliyorsa (bir kenari kalkip donuyor) motorlari hemen kes: drone yere geri
    -- oturur. Yavasca durdurmak, havadaki kenarin ustune devrilmesine yol aciyordu.
    if onGround and (math.abs(s.pitch - st.att0.p) > cfg.tipAbort or math.abs(s.roll - st.att0.r) > cfg.tipAbort) then
      st.armed, st.mode, st.tipAbort = false, "manuel", true
      return M.control(cfg, st, s, cmd, dt, L)
    end
  end
  st.levelB = st.att0 and 0 or 1 -- 1: kalkis bitti, govde duz (trim ogrenimi icin)
  local ki = cfg.kiVz * (onGround and 4 or 1)
  if st.spinUp == false and not (hoverEst + pTerm >= cfg.maxRPM and ez > 0) then
    st.iz = clamp(st.iz + ki * sc * ez * dt, izLo, izHi)
  end
  local collective = clamp(cfg.hoverRPM + st.iz + pTerm, 0, cfg.maxRPM)
  -- kalkista pervaneler 0'dan yumusakca hizlanir
  if st.spinUp ~= false then
    if s.vz > 0.15 and (st.coll or 0) > 0 then
      -- yerden kesildigi RPM = asili kalma RPM'i: tahmini hemen buna esitle (firlamasin)
      -- (pervaneler komutun biraz gerisinden gelir; o farki dus)
      local h = math.max(st.coll - math.max(cfg.liftRate * sc, 15) * 0.8, st.coll * 0.7)
      -- ogrenilen hover'i hemen guncelle (disli/yelken/kargo degisse de dogru kazanclar)
      cfg.hoverRPM, st.iz = h, 0
      st.spinUp = false
      collective = h
    else
      -- yerden kesilene kadar yavasca artir (kayitli hover yanlis olsa bile kalkar)
      local rate = math.max(cfg.liftRate * sc, 15)
      if st.mode == "land" then
        -- yerden kesilmeden inis istendi: pervaneleri yavasca durdur (hover'a firlatma)
        st.coll = math.max((st.coll or 0) - 2 * rate * dt, 0)
      else
        st.coll = math.min((st.coll or 0) + rate * dt, cfg.maxRPM * 0.9)
      end
      collective = st.coll
    end
  end

  -- duz govde: kanatlarin egilemedigi eksende hareket yok; A/D o zaman donus olur
  local level = cfg.levelBody ~= false
  local fwdCmd, sideCmd, yawCmd = cmd.fwd, cmd.side, cmd.yaw
  if level and not L.tiltS then yawCmd, sideCmd = clamp(yawCmd + sideCmd, -1, 1), 0 end
  local fwdTarget = cmd.speed or fwdCmd * cfg.maxSpeed -- cmd.speed: otomatik ucusta m/s
  if level and not L.tiltF then fwdTarget = 0 end
  local maxT = cmd.maxTilt or cfg.maxTilt -- uzun yolda kanatlar daha cok egilebilir

  -- yatay hiz hedefi yumusakca degisir (ani hizlanma/fren yok)
  local step = cfg.accel * dt
  local vf0 = st.vfSp or 0
  -- yavaslarken (fren) daha hizli degisebilir
  local fstep = (math.abs(fwdTarget) < math.abs(vf0) and cmd.brake) and cmd.brake * dt or step
  st.vfSp = vf0 + clamp(fwdTarget - vf0, -fstep, fstep)
  st.vsSp = (st.vsSp or 0) + clamp(sideCmd * cfg.maxSpeed - (st.vsSp or 0), -step, step)

  -- yatay: hiz sensoru varsa hiz kontrolu (birakinca yerinde durur), yoksa dogrudan egim
  local aF, aS
  if s.vf then aF = cfg.kVel * (st.vfSp - s.vf) else aF = st.vfSp / cfg.maxSpeed * cfg.maxTilt end
  if s.vs then aS = cfg.kVel * (st.vsSp - s.vs) else aS = st.vsSp / cfg.maxSpeed * cfg.maxTilt end
  -- Surukleme telafisi: sadece hiz farkina gore egilen kanat, hedef hiza hic ulasamaz
  -- (fark kuculdukce egim azalir; ornek: 30 hedefte 26'da takiliyordu). Hedef hiz icin
  -- gereken egim (dragK x hiz) ucarken ogrenilir ve dogrudan eklenir.
  if s.vf then
    local v = st.vfSp
    -- ivme (suzulmus): sadece hiz gercekten sabitken ogren; drone sallanirken ya da hiz
    -- toparlanirken ogrenirse deger gereginden buyuk cikip sallanmayi buyutur
    if st.prevVf and dt > 0 then
      st.accF = (st.accF or 0) + clamp(dt / 0.5, 0, 1) * ((s.vf - st.prevVf) / dt - (st.accF or 0))
    end
    st.prevVf = s.vf
    if math.abs(v) > 3 and math.abs(v - vf0) < 0.3 * dt and (st.auth or 1) > 0.99 and math.abs(aF) < maxT
        and math.abs(st.accF or 0) < 0.3 and math.max(math.abs(s.pitch), math.abs(s.roll)) < cfg.levelTol then
      cfg.dragK = clamp((cfg.dragK or 0) + cfg.kVel * (v - s.vf) / v * dt / 5, 0, 2)
    end
    aF = aF + (cfg.dragK or 0) * v
  end
  aF, aS = clamp(aF, -maxT, maxT), clamp(aS, -cfg.maxTilt, cfg.maxTilt)
  local fwdTilt, sideTilt, pitchSp, rollSp = 0, 0, 0, 0
  if L.tiltF then fwdTilt = aF elseif not level then pitchSp = clamp(-aF * cfg.attPerTilt, -cfg.maxAtt, cfg.maxAtt) end
  if L.tiltS then sideTilt = aS elseif not level then rollSp = clamp(aS * cfg.attPerTilt, -cfg.maxAtt, cfg.maxAtt) end
  if lb < 1 then
    pitchSp = pitchSp * lb + st.att0.p * (1 - lb)
    rollSp = rollSp * lb + st.att0.r * (1 - lb)
  elseif st.att0 and ((math.abs(s.pitch - pitchSp) < 5 and math.abs(s.roll - rollSp) < 5)
      or st.liftT > cfg.liftLevelTime + 4) then -- (kargo kenardaysa integral olmadan tam duzelmez)
    st.att0 = nil -- duzlesti; yeniden kalkisa kadar normal denge
  end
  -- govde egilmeye baslarsa once duzelt: kanat egimini azalt
  -- Kanat egimi govdeyi devirmeye calisir. Govde levelTol'u gecerse kanat egimi kisilir.
  -- Eskiden bu aninda yapiliyordu: egim kisilir -> govde duzelir -> egim geri gelir -> govde
  -- yine egilir... drone besik gibi sallanir, hiz da salinir. Simdi egim (suzulmus) uzerinden
  -- yavasca ayarlanir: hizli kisilir, yavas acilir; drone govdeyi duz tutabildigi en buyuk
  -- egimde sabitlenir.
  local lean = math.max(math.abs(s.pitch), math.abs(s.roll))
  st.leanF = (st.leanF or lean) + clamp(dt / 0.5, 0, 1) * (lean - (st.leanF or lean))
  local auth = st.auth or 1
  if lean > cfg.levelMax then
    auth = auth - 1.5 * dt -- cok egildi: hemen kis
  else
    auth = auth + clamp(0.15 * (cfg.levelTol - st.leanF), -0.6, 0.08) * dt
  end
  auth = clamp(auth, 0, 1)
  -- cok egildiyse (devriliyor) kanat itkisi ve ileri hiz hedefi sifirlanir, once duzelir
  if lean > 25 then st.vfSp, st.vsSp = 0, 0 end
  fwdTilt, sideTilt = fwdTilt * auth, sideTilt * auth
  st.auth = auth
  local yawEff = clamp(cfg.kYaw * (yawCmd * cfg.maxYawRate - s.yawRate), -cfg.maxTilt, cfg.maxTilt)
  -- Kanat egimi yavasca degisir: hepsi ayni yone egilince govdeyi sallar (tiltRate).
  -- Donus icin sol/sag ters yone egilir; bunlarin tepkisi birbirini goturur, hizli olabilir
  -- (yavas olursa drone donmeyi gec durdurup savrulur).
  st.tc = st.tc or { f = 0, s = 0, y = 0 }
  local function slew(cur, want, rate) return cur + clamp(want - cur, -rate * dt, rate * dt) end
  fwdTilt = slew(st.tc.f, fwdTilt, cfg.tiltRate); st.tc.f = fwdTilt
  sideTilt = slew(st.tc.s, sideTilt, cfg.tiltRate); st.tc.s = sideTilt
  yawEff = slew(st.tc.y, yawEff, cfg.yawTiltRate); st.tc.y = yawEff

  -- denge: on/arka ve sag/sol itki farki
  -- integral: kargo bir kenara yigilsa ya da kanat itkisi govdeyi devirmeye calissa da duz kalir
  local iLim = cfg.iAttMax * sc
  -- agirlik dengesizligi: integral her kalkista sifirdan degil, ogrenilmis degerden baslar
  if st.ip == nil then st.ip, st.ir = (cfg.trimP or 0) * sc, (cfg.trimR or 0) * sc end
  -- Yerdeyken de hedef kalkis anindaki egim oldugu icin yamac egimi integralde birikmez;
  -- kargo kenardaysa hafif taraf kalkmaya baslayinca integral bunu yerden kesilmeden karsilar.
  st.ip = clamp((st.ip or 0) + cfg.kiAtt * sc * (pitchSp - s.pitch) * dt, -iLim, iLim)
  st.ir = clamp((st.ir or 0) + cfg.kiAtt * sc * (s.roll - rollSp) * dt, -iLim, iLim)
  -- kanat egimi govdeyi ne kadar deviriyor? ucarken ogrenilir, egimle birlikte onceden karsilanir
  local fT, sT = st.tilt and st.tilt.__f or 0, st.tilt and st.tilt.__s or 0
  if cfg.kffRate > 0 and st.att0 == nil then
    cfg.ffF = clamp((cfg.ffF or 0) + cfg.kffRate * (pitchSp - s.pitch) * fT / cfg.maxTilt * dt, -cfg.ffMax, cfg.ffMax)
    cfg.ffS = clamp((cfg.ffS or 0) + cfg.kffRate * (s.roll - rollSp) * sT / cfg.maxTilt * dt, -cfg.ffMax, cfg.ffMax)
  end
  local pitchOut = st.ip + sc * ((cfg.ffF or 0) * fT + cfg.kpAtt * (pitchSp - s.pitch) - cfg.kdAtt * st.pitchRate)
  local rollOut = st.ir + sc * ((cfg.ffS or 0) * sT + cfg.kpAtt * (s.roll - rollSp) + cfg.kdAtt * st.rollRate)

  for _, c in ipairs(L) do
    local t = 0
    if c.axis == "f" then t = fwdTilt - c.x * yawEff        -- sol ileri + sag geri = saga don
    elseif c.axis == "s" then t = sideTilt + c.y * yawEff end -- on saga + arka sola = saga don
    t = clamp(t, -maxT, maxT)
    st.tilt = st.tilt or {}
    st.tilt[c.key] = t
    out.tilt[c.key] = t
    -- pervanenin dunyaya gore egimi = kanat egimi + govde egimi (burun asagi 12 derece +
    -- kanat 20 derece = 32 derece); kaldirma kaybini buna gore karsila, yoksa drone alcalir
    local wp, wr = -s.pitch, s.roll
    if c.axis == "f" then wp = wp + t elseif c.axis == "s" then wr = wr + t end
    local lift = collective / math.max(math.cos(math.rad(wp)) * math.cos(math.rad(wr)), 0.5)
    local pf = math.max(cfg.minRPM, math.min(cfg.propFloor * (cfg.hoverRPM + st.iz), collective))
    out.rpm[c.key] = clamp(lift + pitchOut * c.y + rollOut * c.x, pf, cfg.maxRPM)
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
-- Disk doluysa (ucus kaydi vb.) program cokmesin: yazamazsa false doner
local function saveTable(path, t)
  return pcall(function()
    local f = fs.open(path, "w")
    if not f then error("acilamadi") end
    f.write(textutils.serialize(t)); f.close()
  end)
end
-- Ayar surumu: varsayilanlar degisince eski kayitli ayarlar yenileriyle degistirilir
-- (ogrenilen hover RPM korunur)
local TUNE_VERSION = 6
local function loadCfg()
  local cfg = loadTable(CFG_PATH) or {}
  -- 6'dan once ogrenilenler sallanirken ogrenilmis olabilir: sifirdan ogrensin
  if next(cfg) ~= nil and (cfg.tuneVersion or 1) < 6 then cfg.ffF, cfg.ffS, cfg.dragK = nil, nil, nil end
  if next(cfg) ~= nil and (cfg.tuneVersion or 1) < TUNE_VERSION then
    -- ogrenilen / drone'a ozgu degerler korunur
    local keep = { hoverRPM = true, yawSign = true, trimP = true, trimR = true, dragK = true }
    for k, v in pairs(DEFAULTS) do if not keep[k] then cfg[k] = v end end
  end
  cfg.tuneVersion = TUNE_VERSION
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

-- ---------------------------------------------------------------- konum
local atan2 = math.atan2 or math.atan
local function wrap180(a) return (a + 180) % 360 - 180 end
-- yatay yon acisi: atan2(x, z); 0 = guney (+Z), 90 = dogu (+X)
local function yawOf(v) return math.deg(atan2(v[1], v[3])) end
-- Quaternion'u {x,y,z,w} sayilarina cevir. CC: Sable bunu bir quaternion nesnesi olarak
-- verir (v = vektor, a = w); duz tablo ya da dizi gelirse onlari da kabul et.
local function quatParts(q)
  if type(q) ~= "table" then return nil end
  local v = rawget(q, "v")
  if type(v) == "table" and type(rawget(q, "a")) == "number" then return v.x, v.y, v.z, q.a end
  local x, y, z, w = rawget(q, "x"), rawget(q, "y"), rawget(q, "z"), rawget(q, "w")
  if type(x) == "number" and type(w) == "number" then return x, y, z, w end
  if type(q[1]) == "number" and type(q[4]) == "number" then return q[1], q[2], q[3], q[4] end
  return nil
end
-- quaternion ile vektor dondur (cevrilemezse nil)
local function qrot(q, v)
  local x, y, z, w = quatParts(q)
  if not x then return nil end
  local tx, ty, tz = 2 * (y * v[3] - z * v[2]), 2 * (z * v[1] - x * v[3]), 2 * (x * v[2] - y * v[1])
  return { v[1] + w * tx + (y * tz - z * ty), v[2] + w * ty + (z * tx - x * tz), v[3] + w * tz + (x * ty - y * tx) }
end
M.wrap180, M.yawOf, M.qrot = wrap180, yawOf, qrot

-- Dronun dunyadaki konumu. Gemideki bilgisayarin kendi konumu uzak "plot" koordinatinda
-- oldugu icin sirayla: CC: Sable (konum + yon), Astrocompass, GPS (irtifa sensoruyle dogrulanir).
-- donus: {x,y,z} veya nil, on tarafin yon acisi (derece) veya nil, kaynak adi
local function makeLocator(cfg, F, altS, nav)
  local lastBad
  return function()
    local sl = rawget(_G, "sublevel")
    if type(sl) == "table" and sl.getLogicalPose then
      local ok, pose = pcall(sl.getLogicalPose)
      if ok and type(pose) == "table" and type(pose.position) == "table" then
        local p = pose.position
        local okR, fw = pcall(qrot, pose.orientation, F)
        local hdg = (okR and fw) and yawOf(fw) or nil
        if type(p.x) == "number" then return { x = p.x, y = p.y, z = p.z }, hdg, "cc_sable" end
      end
    end
    local hdg
    if nav and cfg.useNavHeading then
      local ok, h = pcall(nav.getHeading)
      if ok and type(h) == "number" then hdg = wrap180(h + yawOf(F)) end
    end
    local ac = rawget(_G, "astrocompass") or rawget(_G, "ac")
    if type(ac) == "table" and ac.getCoord then
      local ok, a, b, c = pcall(ac.getCoord)
      if ok and type(a) == "table" then a, b, c = a.x or a[1], a.y or a[2], a.z or a[3] end
      if ok and type(a) == "number" then return { x = a, y = b, z = c }, hdg, "astrocompass" end
    end
    -- GPS: cevap yoksa "gps_yok"; yukseklik irtifa sensoruyle tutmuyorsa "gps_hatali".
    -- Hicbir zaman kalici kapatilmaz: acilista sensor henuz hazir olmayabilir.
    if gps then
      local x, y, z = gps.locate(1)
      if not x then return nil, hdg, "gps_yok" end
      local ok, h = pcall(altS and altS.getHeight or function() return nil end)
      if ok and type(h) == "number" and h ~= 0 and math.abs(y - h) > 8 then
        lastBad = string.format("GPS y=%d, irtifa=%d", round(y), round(h))
        return nil, hdg, "gps_hatali"
      end
      return { x = x, y = y, z = z }, hdg, "gps"
    end
    return nil, hdg, "gps_yok"
  end, function() return lastBad end
end

-- hedef noktasi: cagirana/takip edilene degil, drone tarafinda biraz yanina
function M.aim(cfg, g, pos)
  g.sx, g.sz = g.x, g.z
  local off = (g.kind == "call" and cfg.callOffset) or (g.kind == "follow" and cfg.followDist) or 0
  if off > 0 and pos then
    local dx, dz = pos.x - g.x, pos.z - g.z
    local d = math.sqrt(dx * dx + dz * dz)
    if d > 1 then g.sx, g.sz = g.x + dx / d * off, g.z + dz / d * off end
  end
end

-- hedefe don ve hizlan (cmd.yaw, cmd.speed); donus: ekran mesaji
local function steer(cfg, st, s, cmd, g, dx, dz, dist)
  if not st.hdg then
    cmd.speed = cmd.speed or 4
    return "Yon belirleniyor (ileri gidiliyor)"
  end
  local err = wrap180(yawOf({ dx, 0, dz }) - st.hdg)
  -- saga donus aciyi kucultur; hedefe cok yakinken aci hizla degisir, sakin don
  -- istenen donus hizi hatayla orantili ve sinirli (ani donus savrulmaya yol acar)
  local yr = clamp(-err * 0.35, -cfg.travelYawRate, cfg.travelYawRate)
  cmd.yaw = clamp(yr / cfg.maxYawRate, -1, 1) * clamp(dist / 20, 0.3, 1)
  if cmd.speed then return nil end
  -- son ana kadar tam hiz; durabilecegi en son mesafede fren
  local arrive = g.kind == "follow" and cfg.followArrive or cfg.arriveDist
  local vmax = math.min(cfg.cruiseSpeed, math.sqrt(2 * cfg.travelBrake * 0.8 * math.max(dist - arrive, 0)))
  -- son metrelerde yavas yaklas (takipte daha atik: yuruyen oyuncunun gerisinde kalmasin)
  vmax = math.min(vmax, math.max(2, dist * (g.kind == "follow" and 0.7 or 0.35)))
  if math.abs(s.yawRate or 0) > 30 then vmax = math.min(vmax, 3) end -- hizla donerken ilerleme
  local align = math.cos(math.rad(math.min(math.abs(err), 90)))
  cmd.speed = math.abs(err) < 45 and vmax * align * align or 0
  local msg = string.format("%s: %d blok", (g.kind == "home" and "Eve") or (g.kind == "follow" and "Takip") or "Cagirana",
    round(dist))
  if (s.vf or 0) > 2 and g.kind ~= "follow" then msg = msg .. string.format(" (~%d sn)", round(dist / s.vf)) end
  return msg
end

-- takip: oyuncunun yaninda havada kal; inmez (inis sadece T / IN ile)
local function follow(cfg, st, s, cmd, g, dx, dz, dist, tnow)
  local near = dist < cfg.followFar
  st.altHold = near and (g.y + cfg.followHeight) or math.max(g.cruise or 0, g.y + cfg.followHeight)
  cmd.maxTilt, cmd.brake, cmd.climb = cfg.cruiseTilt, cfg.travelBrake, cfg.travelClimb
  if near then cmd.descent = cfg.travelDescent end
  -- yerden kalkarken once yuksel (oyuncuya carpmasin)
  if not g.climbed and s.alt >= st.altHold - 3 then g.climbed = true end
  if not g.at or tnow < g.at or tnow - g.at > cfg.followTimeout then
    cmd.speed, cmd.yaw = 0, 0
    return "Takip: konumun gelmiyor, bekliyor"
  end
  if not g.climbed then
    cmd.speed = 0
    return string.format("Takip: yukseliyor (%d / %d)", round(s.alt), round(st.altHold))
  end
  if dist <= cfg.followArrive then
    cmd.speed, cmd.yaw = 0, 0
    return "Takipte (inmek icin IN)"
  end
  return steer(cfg, st, s, cmd, g, dx, dz, dist)
end

-- cagri / eve donus / takip: hedefe ucus komutu (cmd.speed, cmd.yaw, st.altHold doldurur)
-- donus: ekran mesaji (veya nil), varildi mi
function M.travel(cfg, st, s, cmd, tnow)
  local g, p = st.goal, st.pos
  if not g then st.mode = "manuel"; return nil, false end
  if not p or tnow - p.t > 3 then return "Konum alinamiyor, bekleniyor", false end
  if g.kind == "follow" then M.aim(cfg, g, p) end
  local dx, dz = g.sx - p.x, g.sz - p.z
  local dist = math.sqrt(dx * dx + dz * dz)
  st.goalDist = dist
  if g.kind == "follow" then return follow(cfg, st, s, cmd, g, dx, dz, dist, tnow), false end
  -- hedefin ustunden gectiyse (hedef arkada kaldi) geri donmeye ugrasma: oldugu yere in
  local behind = st.hdg and math.abs(wrap180(yawOf({ dx, 0, dz }) - st.hdg)) > 100
  if dist <= cfg.arriveDist or (dist < 25 and behind and (s.vf or 0) > -1) then
    st.goal = nil
    st.mode, st.landT, st.landStill = "land", 0, 0
    st.landFastTo = g.y + 4 -- buraya kadar hizli, sonra yavas inis
    return "Varildi, iniliyor", true
  end
  local msg
  -- irtifa: hedefe kadar seyir irtifasinda kal; ancak hedefe descendDist kala alcalmaya basla
  if dist < cfg.descendDist then
    st.altHold = g.y + 6
    cmd.descent = cfg.travelDescent
  else
    st.altHold = g.cruise
  end
  cmd.maxTilt = cfg.cruiseTilt
  cmd.brake = cfg.travelBrake
  cmd.climb = cfg.travelClimb
  -- kalkista once biraz dik yuksel (engellerden kurtul), sonra yukselirken yola cik.
  -- Seyirde irtifa biraz dusse bile durmaz (eskiden durup tekrar hizlaniyordu).
  g.startAlt = g.startAlt or (g.cruise - cfg.travelHeight)
  if not g.climbed and s.alt >= math.min(g.startAlt + cfg.travelClearance, g.cruise - 5) then g.climbed = true end
  if dist > cfg.descendDist and not g.climbed then
    cmd.speed = 0
    msg = string.format("Yukseliyor (%d / %d)", round(s.alt), round(g.cruise))
  end
  local m = steer(cfg, st, s, cmd, g, dx, dz, dist)
  return m or msg, false
end

-- Optik sensorlerle yerden mesafe ve engelden kacis (M.travel / otopilottan sonra cagrilir).
-- s.opt[yon]: mesafe (blok), false (sensor bir sey gormuyor) veya nil (sensor yok).
-- yonler govdeye gore: down, fwd, back, left, right. s.optR[yon]: sensorun menzili.
-- cmd'yi (hiz siniri, tirmanma) ve st.altHold'u degistirir; donus: ekran mesaji veya nil
function M.avoid(cfg, st, s, cmd)
  local o = s.opt
  if not o or not st.armed or st.mode == "land" or st.takeoff ~= false then return nil end
  local msg
  local function raise(want)
    -- yukari: elle alcalma (Shift) varken zorlamaz; yolculukta seyir irtifasi da yukselir
    if cmd.up ~= 0 then return end
    if not st.altHold or st.altHold < want then st.altHold = want end
    cmd.climb = math.max(cmd.climb or cfg.maxClimb, cfg.travelClimb)
    local g = st.goal
    if st.mode == "travel" and g and g.cruise and g.cruise < want then g.cruise = want end
  end
  -- 1) yer: asagidaki sensor yeri groundMin'den yakin goruyorsa yuksel
  if o.down and o.down < cfg.groundMin then
    raise(s.alt + (cfg.groundMin - o.down) + 0.5)
    msg = string.format("Yere yakin (%.1f blok), yukseliyor", o.down)
  end
  -- 2) hareket yonundeki engel: durabilecegi hizi asma, engel gorunurse yuksel
  local DIRS = { { "fwd", "f", 1 }, { "back", "f", -1 }, { "right", "s", 1 }, { "left", "s", -1 } }
  for _, dd in ipairs(DIRS) do
    local key, ax, sg = dd[1], dd[2], dd[3]
    local r = o[key]
    if r ~= nil then
      local v = ((ax == "f" and s.vf or s.vs) or 0) * sg
      local want = ax == "f" and (cmd.speed or cmd.fwd * cfg.maxSpeed) or cmd.side * cfg.maxSpeed
      if want * sg > 0 or v > 1 then
        local free = r or (s.optR and s.optR[key]) or 15
        local room = free - cfg.obstDist
        local vlim = room > 0 and math.sqrt(2 * cfg.obstBrake * room) or 0
        if r or (cfg.obstSpeedCap and (not s.optCap or s.optCap[key])) then
          if ax == "f" then
            if cmd.speed then
              if sg > 0 then cmd.speed = math.min(cmd.speed, vlim) end
            elseif sg > 0 then cmd.fwd = math.min(cmd.fwd, vlim / cfg.maxSpeed)
            else cmd.fwd = math.max(cmd.fwd, -vlim / cfg.maxSpeed) end
            -- hiz hedefi en az obstBrake'ten hizli dussun (plan bununla yapildi)
            cmd.brake = math.max(cmd.brake or cfg.accel, cfg.obstBrake * 1.5)
          elseif sg > 0 then cmd.side = math.min(cmd.side, vlim / cfg.maxSpeed)
          else cmd.side = math.max(cmd.side, -vlim / cfg.maxSpeed) end
        end
        if r then
          raise(s.alt + cfg.obstClimb)
          msg = string.format("Engel (%s) %d blok: %s", ({ fwd = "onde", back = "arkada", left = "solda", right = "sagda" })[key],
            round(r), room > 0 and "yavasliyor, yukseliyor" or "durdu, yukseliyor")
        end
      end
    end
  end
  return msg
end

-- Geo scanner taramasindan optik sensor gibi mesafeler.
-- sc.list: { {x,y,z}, ... } tarayiciya gore dunya eksenlerinde (tarandigi andaki konuma gore)
-- off: tarandigindan beri drone'un yer degistirmesi {x,y,z} (dunya), hdg: on tarafin yon acisi
-- donus: { down=, fwd=, back=, left=, right= } (mesafe ya da false; hdg yoksa sadece down)
function M.geoOpt(cfg, sc, off, hdg)
  local o = { down = false }
  local dirs
  if hdg then
    local h = math.rad(hdg)
    local fx, fz = math.sin(h), math.cos(h) -- yawOf'un tersi: 0 = +Z, 90 = +X
    local rx, rz = -fz, fx                   -- saga 90 derece
    dirs = { fwd = { fx, fz }, back = { -fx, -fz }, right = { rx, rz }, left = { -rx, -rz } }
    for k in pairs(dirs) do o[k] = false end
  end
  local ox, oy, oz = off and off.x or 0, off and off.y or 0, off and off.z or 0
  for _, b in ipairs(sc.list) do
    local x, y, z = b[1] - ox, b[2] - oy, b[3] - oz
    -- yer: tarayicinin altindaki kare
    if y < -0.5 and math.abs(x) <= cfg.geoFoot + 0.5 and math.abs(z) <= cfg.geoFoot + 0.5 then
      local d = -y - 0.5 - cfg.geoBelow
      if o.down == false or d < o.down then o.down = d end
    end
    -- engel: drone'un yuksekligindeki bloklar, hareket yonunde koridorda
    if dirs and y >= -cfg.geoBelow - 1 and y <= cfg.geoUp then
      for k, u in pairs(dirs) do
        local t = x * u[1] + z * u[2]
        if t > 0.5 and math.abs(-x * u[2] + z * u[1]) <= cfg.geoWide + 0.5 then
          local d = t - 0.5
          if o[k] == false or d < o[k] then o[k] = d end
        end
      end
    end
  end
  return o
end

-- Iki taramanin ayni olup olmadigi (drone yukselmisken ayniysa tarayici dunyayi degil
-- sadece drone'un kendi plot alanini goruyordur)
function M.geoSame(a, b)
  if #a.list ~= #b.list then return false end
  local set = {}
  for _, p in ipairs(a.list) do set[p[1] .. "," .. p[2] .. "," .. p[3] .. "," .. p[4]] = true end
  for _, p in ipairs(b.list) do
    if not set[p[1] .. "," .. p[2] .. "," .. p[3] .. "," .. p[4]] then return false end
  end
  return true
end

-- geo scanner'in scan() cevabini {x,y,z,ad} listesine cevirir (hava ve tarayicinin kendisi haric)
local function geoList(res)
  local list = {}
  for _, b in pairs(res) do
    if type(b) == "table" and type(b.x) == "number" and type(b.y) == "number" and type(b.z) == "number" then
      local name = tostring(b.name or "?")
      if not name:find("air", 1, true) and not (b.x == 0 and b.y == 0 and b.z == 0) then
        list[#list + 1] = { b.x, b.y, b.z, name }
      end
    end
  end
  return list
end

local OPT_DIRS = { "asagi", "ileri", "geri", "sol", "sag" }
local OPT_KEY = { asagi = "down", ileri = "fwd", geri = "back", sol = "left", sag = "right" }
local OPT_VALID = { down = true, fwd = true, back = true, left = true, right = true }

-- ---------------------------------------------------------------- kurulum
-- Satir okur. anim verilirse cevap gelene kadar arka planda calisir
-- (ornegin motoru duzenli araliklarla cevirir, boylece bakmaya vakit olur).
local function readWhile(anim)
  if not anim then return read() end
  local a
  parallel.waitForAny(function() a = read() end, anim)
  return a
end
local function ask(prompt, default, anim)
  write(prompt .. (default ~= nil and (" [" .. tostring(default) .. "]") or "") .. ": ")
  local a = readWhile(anim)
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
local function askCorner(allowSkip, anim)
  print("  1=on-sol 2=on-sag 3=arka-sol 4=arka-sag" .. (allowSkip and " 0=hicbiri" or ""))
  while true do
    local n = tonumber(ask("  Kose", nil, anim))
    if n == 0 and allowSkip then return nil end
    if n and ORDER[n] then return ORDER[n] end
  end
end

-- Desteklenen motorlar (tur -> hiz verme fonksiyonu):
--  * Creative motor
--  * Rotation Speed Controller: Create: New Age elektrik motorunun (ComputerCraft destegi yok)
--    hemen arkasina konur; motor sabit hizda doner, bilgisayar kontrolcunun cikis hizini ayarlar.
local MOTOR_TYPES = {
  { type = "Create_CreativeMotor", fn = "setGeneratedSpeed" },
  { type = "Create_RotationSpeedController", fn = "setTargetSpeed" },
}
local function motorFn(name)
  for _, m in ipairs(MOTOR_TYPES) do
    if peripheral.hasType(name, m.type) then return m.fn end
  end
  return "setGeneratedSpeed"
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
-- calisma aninda kullanilan sarmalayici: m.set(rpm)
local function wrapMotor(name)
  local p = name and peripheral.wrap(name)
  if not p then return nil end
  return { set = p[motorFn(name)] }
end
local function setRPM(name, rpm) peripheral.call(name, motorFn(name), round(rpm)) end
local function angleOf(name) return peripheral.call(name, "getTargetAngle") end

-- Optik sensor: menzili sunucunun izin verdigi en buyuk degere cek, okunani dondur.
-- (Sunucu ayari: simulated-server.toml -> optical_sensor_max_range, varsayilan 15)
local function opticalMaxRange(name)
  pcall(peripheral.call, name, "setRange", 4096)
  local ok, r = pcall(peripheral.call, name, "getRange")
  return ok and type(r) == "number" and r or nil
end
local function opticalRead(name)
  local ok, hit = pcall(peripheral.call, name, "hasHit")
  if not ok then return nil end
  if not hit then return false end
  local ok2, d = pcall(peripheral.call, name, "getDistance")
  return ok2 and type(d) == "number" and d or nil
end

-- Optik sensorlerin govdeye gore hangi yone baktigini sorar (cfg.optical)
local function setupOptical(cfg)
  local names = namesOfType("optical_sensor")
  cfg.optical = {}
  print("")
  if #names == 0 then
    print("Optik sensor yok (yerden mesafe / engel kacisi kapali).")
    return
  end
  print("Optik sensorler: asagi bakan yerden mesafeyi tutar, ileri/geri/sol/sag bakanlar")
  print("engel gorunce drone'u yavaslatip yukseltir. Sensorun onune blok koyup 'o' ile")
  print("okuyarak hangisi oldugunu bulabilirsiniz.")
  for _, n in ipairs(names) do
    local r = opticalMaxRange(n)
    while true do
      local d = opticalRead(n)
      print(string.format("%s: %s (menzil %s)", n, d == nil and "okunamadi" or (d and string.format("%.1f blok", d) or "bos"),
        r and tostring(r) or "?"))
      local opts = { "o", "yok" }
      for i, k in ipairs(OPT_DIRS) do table.insert(opts, i, k) end
      local a = askChoice("  Govdeye gore nereye bakiyor", opts, "o")
      if a ~= "o" then
        if a ~= "yok" then cfg.optical[#cfg.optical + 1] = { name = n, dir = OPT_KEY[a] } end
        break
      end
    end
  end
  for _, n in ipairs(names) do
    local r = opticalMaxRange(n)
    if r and r < 32 then
      print("Not: menzil " .. r .. " blok. Hizli ucusta engeli gec gorur; drone bu yuzden yavaslar.")
      print("  Sunucu ayarinda optical_sensor_max_range'i buyutun (ornek 96).")
      break
    end
  end
end

local function setup()
  term.clear(); term.setCursorPos(1, 1)
  print("=== Kargo Drone Kurulum ===")
  local cfg = loadCfg()
  local modem = openModem()
  if not modem then print("UYARI: kablosuz/ender modem yok; kumanda ve pod'lar calismaz.") end
  -- once her seyi durdur: yeni konan motor/hiz kontrolcusu kendi varsayilan hiziyla donmesin
  local stopped = 0
  for _, m in ipairs(motorNames()) do
    if pcall(setRPM, m, 0) then stopped = stopped + 1 end
  end
  if modem then rednet.broadcast({ t = "spd", v = 0 }, POD_PROTO) end
  print(stopped .. " motor / hiz kontrolcusu durduruldu (0 RPM).")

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
    local i = idx[tostring(peripheral.call(n, "getAxis")):lower()]
    if i and F[i] ~= 0 and not cfg.velF then cfg.velF = { name = n, sign = F[i] }
    elseif i and R[i] ~= 0 and not cfg.velS then cfg.velS = { name = n, sign = R[i] } end
  end
  print("Hiz sensoru ileri: " .. (cfg.velF and cfg.velF.name or "YOK") ..
    ", yan: " .. (cfg.velS and cfg.velS.name or "YOK"))
  if not (cfg.velF and cfg.velS) then print("  (sensorsuz drone birakinca kayar; 2 velocity sensor onerilir)") end

  -- her motoru yavasca cevir, kullaniciya ne oldugunu sor
  local motors = motorNames()
  local swivels = namesOfType("swivel_bearing")
  print("")
  print(#motors .. " motor (creative / hiz kontrolcusu) bulundu" .. (#swivels > 0 and (", " .. #swivels .. " swivel bearing") or "") .. ".")
  print("Drone YERDE, kanatlar DUZ (pervaneler yukari")
  print("bakiyor) olmali. Enter...")
  read()
  cfg.corners = {}
  for _, k in ipairs(ORDER) do cfg.corners[k] = {} end
  local PROBE = 6 -- RPM; 1 sn ~ 36 derece
  local leftover = {}
  -- pervane testi: cevap gelene kadar 3 sn 48 RPM doner, 1.5 sn durur, tekrar
  local function pulse(set)
    return function()
      while true do set(48); sleep(3); set(0); sleep(1.5) end
    end
  end
  for i, m in ipairs(motors) do
    print("")
    print(("Motor %d/%d: cevap verene kadar yavasca 1 sn"):format(i, #motors))
    print("donup 1 sn geri donecek, izleyin...")
    -- net: motorun baslangica gore ne kadar dondugu (RPM x sn); sonunda kanadi geri almak icin
    local net, cur, curAt = 0, 0, now()
    local function drive(r)
      local t = now()
      net = net + cur * (t - curAt); cur, curAt = r, t
      setRPM(m, r)
    end
    local function moveBy(d)
      drive(0)
      if math.abs(d) > 0.05 then drive(sign(d) * PROBE); sleep(math.abs(d) / PROBE); drive(0) end
    end
    local before = {}
    for _, sw in ipairs(swivels) do before[sw] = angleOf(sw) end
    drive(PROBE); sleep(1); drive(0)
    local el = net / PROBE
    local full = net
    sleep(0.3)
    local best, bestD = nil, 0
    for _, sw in ipairs(swivels) do
      local d = wrap180(angleOf(sw) - before[sw]) -- 359 -> 1 gecisi 2 derece
      if math.abs(d) > 1 and math.abs(d) > math.abs(bestD) then best, bestD = sw, d end
    end
    -- cevap gelene kadar: 1 sn bekle, geri (veya ileri) git, tekrar
    local function wiggle()
      while true do
        sleep(1)
        drive(0)
        moveBy(((net > full / 2) and 0 or full) - net)
      end
    end
    print("Ne oldu?")
    print("  1 = bir PERVANE dondu")
    print("  2 = bir KANAT egildi")
    print("  3 = baska bir sey / hicbir sey")
    local what = askChoice("Secim", { "1", "2", "3" }, best and "2" or nil, wiggle)
    drive(0)
    if what == "2" then
      print("Hangi kosenin kanadi egildi?")
      local k = askCorner(false, wiggle)
      drive(0)
      local dir = askChoice("Kanat DUZ halinden egilirken pervanenin TEPESI hangi yone gidiyor?", { "on", "arka", "sag", "sol" }, nil, wiggle)
      drive(0)
      local c = cfg.corners[k]
      c.tiltMotor, c.zero = m, 0
      c.axis = (dir == "on" or dir == "arka") and "f" or "s"
      c.tiltSign = (dir == "on" or dir == "sag") and 1 or -1 -- +RPM bu yone eger
      local rate
      if best then
        -- swivel bearing bulundu: aciyi ondan okuyarak (kapali dongu) surulur
        c.swivel, c.rpmDir = best, sign(bestD)
        c.tiltSign = c.tiltSign * c.rpmDir
        rate = math.abs(bestD) / (PROBE * el)
        c.zero = before[best]
        print("  (swivel bearing ile aci olculuyor)")
      else
        -- aci sensoru yok: motorun ne kadar dondugunden aci hesaplanir
        c.swivel, c.rpmDir = nil, 1
        local deg = tonumber(ask("1 sn'de yaklasik kac derece egiliyor?", round(6 * PROBE * el), wiggle)) or 6 * PROBE * el
        drive(0)
        rate = math.max(deg, 1) / (PROBE * el)
      end
      c.rate = rate
      c.kTilt = clamp(5 / math.max(rate, 0.1), 0.2, 4)
      print("  -> " .. CORNERS[k].label .. " kanat motoru tamam")
    end
    -- geri al: motoru basladigi yere dondur
    moveBy(-net)
    if what == "1" then
      local spin = pulse(function(v) setRPM(m, v) end)
      print("Pervane cevap verene kadar 48 RPM ile 3 sn donup")
      print("1.5 sn duracak.")
      print("Hangi kosenin pervanesi?")
      local k = askCorner(false, spin)
      setRPM(m, 0)
      local c = cfg.corners[k]
      c.speed = { motor = m }
      c.speedSign = askYes("Pervane havayi ASAGI itiyor mu (drone'u kaldiran yon)?", true, spin) and 1 or -1
      setRPM(m, 0)
    elseif what == "3" then
      leftover[#leftover + 1] = m
    end
  end

  -- kanattaki hiz motorlari icin pod bilgisayarlar
  local pods = {}
  if modem then
    rednet.broadcast({ t = "ping" }, POD_PROTO)
    local stop = os.startTimer(1.5)
    while true do
      local e, a, b, c = os.pullEvent()
      if e == "timer" and a == stop then break end
      if e == "rednet_message" and c == POD_PROTO and type(b) == "table" and b.t == "pong" then
        if b.master == nil or b.master == os.getComputerID() then pods[#pods + 1] = a
        else print("Pod #" .. a .. " baska drone'a bagli, atlandi (pod'da 'pod reset').") end
      end
    end
  end
  for _, id in ipairs(pods) do
    print("")
    print("Pod #" .. id .. ": pervane cevap verene kadar 48 RPM")
    print("ile 3 sn donup 1.5 sn duracak, izleyin...")
    local function podSet(v) rednet.send(id, { t = "spd", v = v }, POD_PROTO) end
    -- pod 2 sn mesaj almazsa yavaslar: donerken her saniye tekrar gonder
    local spin = function()
      while true do
        for _ = 1, 3 do podSet(48); sleep(1) end
        podSet(0); sleep(1.5)
      end
    end
    print("Hangi kosenin pervanesi donuyor?")
    local k = askCorner(true, spin)
    podSet(0)
    if k then
      local c = cfg.corners[k]
      c.speed = { pod = id }
      c.speedSign = askYes("Pervane havayi ASAGI itiyor mu (drone'u kaldiran yon)?", true, spin) and 1 or -1
      podSet(0)
      rednet.send(id, { t = "bind", corner = k }, POD_PROTO)
    end
  end

  setupOptical(cfg)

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
    if not c.tiltMotor then print("Not: " .. CORNERS[k].label .. " kanat motoru yok (sabit pervane)") end
  end
  saveTable(CFG_PATH, cfg)
  saveTable(STATE_PATH, { armed = false, est = {} }) -- kanatlar simdi duz
  print(ok and "Kurulum kaydedildi. 'drone' ile baslatin." or "Kaydedildi ama eksik kose var; ucmaz.")
  print("Kanatlar zamanla kayarsa: 'drone sifirla'")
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
  local winch = wrapMotor(cfg.winch)
  if not gimbal or not altS then error("Sensorlere ulasilamiyor (avionics controller / kablo?)", 0) end
  -- optik sensorler: yon -> isimler, menzil (yon basina en kisasi)
  local geo = cfg.useGeo and namesOfType("geoScanner")[1]
  geo = geo and peripheral.wrap(geo) or nil
  local opticals, optR = {}, {}
  for _, o in ipairs(cfg.optical or {}) do
    if peripheral.isPresent(o.name) and OPT_VALID[o.dir] then
      opticals[#opticals + 1] = o
      local r = opticalMaxRange(o.name)
      if r then optR[o.dir] = math.min(optR[o.dir] or r, r) end
    end
  end
  local rt = {}
  for _, k in ipairs(ORDER) do
    local c = cfg.corners[k]
    rt[k] = {
      cfg = c,
      swivel = wrap(c.swivel), tiltMotor = wrapMotor(c.tiltMotor),
      speedMotor = c.speed.motor and wrapMotor(c.speed.motor) or nil,
    }
  end

  local st = { armed = false, mode = "manuel", iz = 0 }
  local saved = loadTable(STATE_PATH)
  local msg = ""
  if cfg.levelBody ~= false and not L.tiltS then msg = "Govde duz modu: A/D de doner" end
  if cfg.levelBody ~= false and not L.tiltF then msg = "Govde duz modu: kanatlar ileri egilmiyor, W/S calismaz" end
  -- aci sensoru olmayan kanatlarin tahmini acisi (motor RPM x sure)
  local est, estRpm, estAt = (saved and saved.est) or {}, {}, {}
  local function estAngle(k, t)
    local c = cfg.corners[k]
    return (est[k] or 0) + (estRpm[k] or 0) * (c.rate or 6) * (t - (estAt[k] or t))
  end
  local function estFold(t)
    for _, k in ipairs(ORDER) do est[k] = estAngle(k, t); estAt[k] = t end
  end
  local function writeState()
    estFold(now())
    saveTable(STATE_PATH, { armed = st.armed, mode = st.mode, est = est, goal = st.goal, logging = st.logging })
  end
  local function saveState()
    writeState()
    if not st.armed then saveTable(CFG_PATH, cfg) end -- ogrenilen hover RPM'i sakla
  end
  if saved and saved.armed then
    -- yeniden baslatma (chunk yuklendi vb.) havadayken: kaldigi yerden devam
    st.armed, st.mode = true, (saved.mode == "land") and "land" or "manuel"
    st.spinUp, st.takeoff = false, false -- havada: pervaneleri sifirdan baslatma
    msg = "Yeniden baslatildi, irtifa tutuluyor"
    if saved.mode == "travel" and saved.goal then
      st.mode, st.goal = "travel", saved.goal
      msg = "Yeniden baslatildi, yola devam"
    end
  end

  local locate, locBad = makeLocator(cfg, F, altS, nav)
  local s = {}
  -- istege bagli sensor: okunamazsa nil (drone'u indirmez)
  local function opt(f, ...)
    local ok, v = pcall(f, ...)
    if ok and type(v) == "number" then return v end
    return nil
  end
  -- Sensorler AYNI ANDA okunur. Bu mod cagrilarinin cogu oyunun ana is parcacigini
  -- bekler (her biri 1 tick = 50 ms); sirayla okununca bir kare 10+ tick suruyordu ve
  -- denge kontrolu yarim saniye gecikmeyle calisip drone'u besik gibi sallandiriyordu.
  -- extra: ayni tick'te calisacak motor yazma isleri (bir onceki karenin ciktilari)
  local function readSensors(extra)
    local r, ang, crit = {}, {}, nil
    local function need(key, f) -- zorunlu sensor: okunamazsa kare gecersiz
      return function()
        local ok, v = pcall(f)
        if ok and v ~= nil then r[key] = v else crit = crit or (ok and "bos deger" or v) end
      end
    end
    local jobs = {
      need("g", gimbal.getGravity), need("w", gimbal.getAngularRates),
      need("alt", altS.getHeight), need("vz", altS.getVerticalSpeed),
    }
    if velF then jobs[#jobs + 1] = function() r.vf = opt(velF.getVelocity) end end
    if velS then jobs[#jobs + 1] = function() r.vs = opt(velS.getVelocity) end end
    for _, k in ipairs(ORDER) do
      if rt[k].swivel then jobs[#jobs + 1] = function() ang[k] = opt(rt[k].swivel.getTargetAngle) end end
    end
    if nav then
      jobs[#jobs + 1] = function()
        local ok, n = pcall(function()
          if not nav.hasTarget() then return nil end
          return { bearing = nav.getBearing(), dist = nav.getDistanceToTarget(), vOff = nav.getVerticalOffsetToTarget() }
        end)
        if ok and type(n) == "table" and type(n.bearing) == "number" and type(n.dist) == "number" then
          n.vOff = tonumber(n.vOff) or 0
          r.nav = n
        end
      end
    end
    local optD = {}
    for i, o in ipairs(opticals) do jobs[#jobs + 1] = function() optD[i] = opticalRead(o.name) end end
    for _, j in ipairs(extra or {}) do jobs[#jobs + 1] = j end
    parallel.waitForAll(table.unpack(jobs))
    -- ayni yondeki sensorlerin en yakini; okunamayan sensor yok sayilir
    local opt
    for i, o in ipairs(opticals) do
      local d = optD[i]
      if d ~= nil then
        opt = opt or {}
        local cur = opt[o.dir]
        if cur == nil or (d and (cur == false or d < cur)) then opt[o.dir] = d end
      end
    end
    -- optik sensorler engel gorunmese de hiz siniri koyar (menzilleri biliniyor)
    local cap = {}
    for k in pairs(optR) do cap[k] = true end
    -- geo scanner (sadece dunyayi gordugu dogrulandiysa)
    local sc = st.geo
    if sc and cfg.geoMode == "dunya" and now() - sc.t < 4 then
      local off
      if sc.pos and st.pos then off = { x = st.pos.x - sc.pos.x, y = 0, z = st.pos.z - sc.pos.z } end
      if r.alt and sc.alt then off = off or { x = 0, z = 0 }; off.y = r.alt - sc.alt end
      local g = M.geoOpt(cfg, sc, off, st.hdg)
      opt = opt or {}
      for k, d in pairs(g) do
        local cur = opt[k]
        if cur == nil or (d and (cur == false or d < cur)) then opt[k] = d end
      end
    end
    s.opt, s.optR, s.optCap = opt, optR, cap
    -- kanat acilari her karede yeniden yazilir; okunamayan kanadin motoru durur
    -- (eski aciyla surulurse kanat donmeye devam ederdi)
    local tn = now()
    for _, k in ipairs(ORDER) do
      if not rt[k].swivel and rt[k].tiltMotor then ang[k] = estAngle(k, tn) end
    end
    s.ang = ang
    s.vf = r.vf and r.vf * cfg.velF.sign or nil
    s.vs = r.vs and r.vs * cfg.velS.sign or nil
    s.nav = r.nav
    if crit then error(crit, 0) end
    s.pitch, s.roll, s.yawRate = M.attitude(cfg, r.g, r.w, F, R)
    -- gyro'nun burun/yatis eksenleri (dogrulugu ucarken kontrol edilir, bkz. M.gyroCheck)
    local w = r.w
    if type(w) == "table" and type(w[1]) == "number" and type(w[3]) == "number" then
      s.gp, s.gr = dot(w, R), dot(w, F)
    else
      s.gp, s.gr = nil, nil
    end
    s.alt, s.vz = r.alt, r.vz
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
  -- ucus kaydi: L ile ac/kapa, /flightlog.csv (saniyede ~10 satir, en fazla ~10 dk)
  local logF, logN, logT0 = nil, 0, 0
  local LOG_COLS = "t,mode,armed,alt,altHold,vz,vzSp,pitch,roll,pitchRate,rollRate,yawRate,vf,vs," ..
    "cFwd,cSide,cUp,cYaw,cSpeed,coll,iz,ip,ir,auth,hover,ffF," ..
    "rpmFL,rpmFR,rpmBL,rpmBR,tiltFL,tiltFR,tiltBL,tiltBR,angFL,angFR,angBL,angBR,goalDist,hdg,loopMs,gyroP,gyroR,trimP,trimR,dragK,ffS,gnd,obstF"
  local function logStop(why, keep)
    if logF then logF.close(); logF = nil; msg = "Kayit bitti (" .. logN .. " satir) " .. (why or "") end
    if not keep then st.logging = false end
  end
  local LOG_MIN_FREE = 96 * 1024 -- kayit diskte en az bu kadar yer birakir (program/ayarlar icin)
  local logAt = 0
  local function logStart(resume)
    if fs.getFreeSpace("/") < LOG_MIN_FREE * 1.5 then
      if not resume then msg = "Diskte yer yok: once 'rm flightlog.csv'" end
      st.logging = false
      return
    end
    local ok = pcall(function()
      if resume and fs.exists("/flightlog.csv") then
        -- bilgisayar yeniden basladi (chunk vb.): ayni kayda devam
        logF = fs.open("/flightlog.csv", "a")
        logF.writeLine("# yeniden baslatildi")
      else
        logF = fs.open("/flightlog.csv", "w")
        logF.writeLine(LOG_COLS)
      end
    end)
    if not ok or not logF then
      if logF then pcall(logF.close) end
      logF, st.logging = nil, false
      msg = "Kayit acilamadi (disk dolu?)"
      return
    end
    logN, logT0 = 0, now()
    st.logging = true
    msg = "Ucus kaydi basladi (L ile durdur)"
  end
  if saved and saved.logging then logStart(true) end
  local function logRow(out, cmd)
    if not logF then return end
    -- saniyede 10 satir yeter (dosya kucuk kalsin)
    local tn = now()
    if tn - logAt < 0.095 then return end
    logAt = tn
    local function f(v) return v == nil and "" or (type(v) == "number" and string.format("%.1f", v) or tostring(v)) end
    local row = { string.format("%.2f", tn - logT0), st.mode, st.armed and 1 or 0, f(s.alt), f(st.altHold), f(s.vz), f(st.vzSp),
      f(s.pitch), f(s.roll), f(st.pitchRate), f(st.rollRate), f(s.yawRate), f(s.vf), f(s.vs),
      f(cmd.fwd), f(cmd.side), f(cmd.up), f(cmd.yaw), f(cmd.speed), f(out.collective), f(st.iz), f(st.ip), f(st.ir),
      f(st.auth), f(cfg.hoverRPM), f(cfg.ffF) }
    for _, k in ipairs(ORDER) do row[#row + 1] = f(out.rpm[k]) end
    for _, k in ipairs(ORDER) do row[#row + 1] = f(out.tilt[k]) end
    for _, k in ipairs(ORDER) do row[#row + 1] = f(s.ang and s.ang[k]) end
    row[#row + 1] = f(st.goalDist); row[#row + 1] = f(st.hdg); row[#row + 1] = f((st.loopDt or 0) * 1000)
    local gp, gr = st.gyro and st.gyro.p, st.gyro and st.gyro.r
    row[#row + 1] = f(gp and gp.ok and s.gp and s.gp * gp.k or nil); row[#row + 1] = f(gr and gr.ok and s.gr and s.gr * gr.k or nil)
    row[#row + 1] = f(cfg.trimP); row[#row + 1] = f(cfg.trimR)
    row[#row + 1] = string.format("%.3f", cfg.dragK or 0); row[#row + 1] = f(cfg.ffS)
    row[#row + 1] = f(s.opt and s.opt.down or nil); row[#row + 1] = f(s.opt and s.opt.fwd or nil)
    logF.writeLine(table.concat(row, ","))
    logN = logN + 1
    if logN % 20 == 0 then
      logF.flush()
      if fs.getFreeSpace("/") < LOG_MIN_FREE then logStop("(disk doldu)") end
    end
  end

  local function action(a, arg)
    if a == "arm" then
      if not st.armed then
        st.armed, st.mode, st.iz = true, "manuel", 0
        st.landT, st.landStill = 0, 0
        st.altHold = s.alt and (s.alt + cfg.takeoffHeight) or nil
        msg = "Kalkis"
      else
        st.mode, st.landFastTo = "land", nil; st.landT, st.landStill = 0, 0; msg = "Iniliyor"
      end
      saveState()
    elseif a == "kill" then
      if now() - killAt < 1.5 then
        st.armed = false; msg = "ACIL DURDURMA"; saveState()
      else
        killAt = now(); msg = "Acil durdurma icin K'ye tekrar basin"
      end
    elseif a == "fpos" then
      -- takip edilen oyuncunun yeni konumu (takip kapaliysa yok sayilir)
      local g = st.goal
      if st.mode == "travel" and g and g.kind == "follow" and type(arg) == "table" and type(arg.x) == "number" then
        g.x, g.y, g.z, g.at = arg.x, arg.y or g.y, arg.z, now()
        g.cruise = math.max(g.cruise or -1000, cfg.travelAltMin, g.y + cfg.travelHeight)
      end
    elseif a == "call" or a == "home" or a == "follow" then
      local g
      if a == "home" then
        if not cfg.home then msg = "Ev konumu yok: drone'da 'drone ev'"; return end
        g = { x = cfg.home.x, y = cfg.home.y, z = cfg.home.z, kind = "home" }
      else
        if type(arg) ~= "table" or type(arg.x) ~= "number" or type(arg.y) ~= "number" then
          msg = "Cagri: konum gelmedi"; return
        end
        g = { x = arg.x, y = arg.y, z = arg.z, kind = a, at = now() }
      end
      if not st.pos then
        msg = ({ gps_yok = "Drone GPS cevabi alamiyor (modem/GPS menzili?)",
          gps_hatali = "Drone'un GPS konumu tutmuyor: " .. tostring(locBad and locBad() or "") })[st.posSrc or ""]
          or "Drone kendi konumunu bilmiyor (drone konum)"
        return
      end
      -- cagirana degil, biraz yanina in
      M.aim(cfg, g, st.pos)
      g.cruise = math.max(cfg.travelAltMin, math.max(s.alt or g.y, g.y) + cfg.travelHeight)
      g.startAlt = s.alt or g.y
      st.goal = g
      if not st.armed then
        st.armed, st.iz, st.landT, st.landStill = true, 0, 0, 0
      end
      st.mode = "travel"
      msg = ({ home = "Eve donuluyor", call = "Cagriliyor, yola cikildi", follow = "Takip basladi (inmek icin IN)" })[a]
      saveState()
    elseif a == "log" then
      if logF then logStop() else logStart() end
      writeState()
    elseif a == "sethome" then
      if not st.pos then msg = "Konum yok, ev kaydedilemedi"; return end
      cfg.home = { x = st.pos.x, y = s.alt or st.pos.y, z = st.pos.z }
      saveTable(CFG_PATH, cfg)
      msg = string.format("Ev kaydedildi: %d %d %d", round(cfg.home.x), round(cfg.home.y), round(cfg.home.z))
    elseif a == "auto" then
      if st.mode == "auto" then st.mode = "manuel"; msg = "Otopilot kapali"
      elseif not nav then msg = "Navigation table yok"
      elseif st.armed then st.mode = "auto"; msg = "Otopilot: nav table hedefine"
      else msg = "Once kalkis yapin (T)" end
    end
  end
  local ACTKEYS = { [keys.t] = "arm", [keys.k] = "kill", [keys.g] = "auto", [keys.h] = "home", [keys.j] = "sethome",
    [keys.l] = "log" }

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
          remoteIds[a] = now(); action(b.a, b)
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
  -- Motorlar sadece tam sayi RPM alir. Pervaneler az RPM'de asili kaliyorsa 1 RPM buyuk bir
  -- itki farki demek; kesirli kismi biriktirip sirayla yukari/asagi yuvarlayarak (titresim gibi)
  -- ortalamada istenen kesirli RPM elde edilir. Pervanenin ataleti bunu yumusatir.
  local dither = {}
  local function writeOutputs(out, cmd)
    local jobs = {}
    for _, k in ipairs(ORDER) do
      local r, c = rt[k], rt[k].cfg
      local want = out.rpm[k] * (c.speedSign or 1)
      local rpm = round(want + (dither[k] or 0))
      dither[k] = clamp((dither[k] or 0) + want - rpm, -1, 1)
      if c.speed.pod then
        if rpm ~= last.rpm[k] or now() - (last.podAt[k] or 0) > 0.3 then
          rednet.send(c.speed.pod, { t = "spd", v = rpm }, POD_PROTO)
          last.rpm[k], last.podAt[k] = rpm, now()
        end
      elseif rpm ~= last.rpm[k] then
        last.rpm[k] = rpm
        jobs[#jobs + 1] = function()
          -- motor ulasilamazsa program cokmesin; sonraki karede tekrar denenir
          if not pcall(r.speedMotor.set, rpm) then last.rpm[k] = nil end
        end
      end
      if r.tiltMotor then
        local mr = 0
        -- aci 0/360 sinirindan gecebilir: farkin kisa yolu
        local err = s.ang[k] and wrap180(c.zero + c.tiltSign * (out.tilt[k] or 0) - s.ang[k]) or 0
        if math.abs(err) > cfg.tiltDeadband then
          mr = clamp(round(err * c.kTilt * c.rpmDir), -cfg.maxTiltRPM, cfg.maxTiltRPM)
          if mr == 0 then mr = sign(err) * c.rpmDir end
        end
        if mr ~= last.tilt[k] then
          last.tilt[k] = mr
          if not r.swivel then
            local t = now()
            est[k], estAt[k], estRpm[k] = estAngle(k, t), t, mr
          end
          jobs[#jobs + 1] = function()
            if not pcall(r.tiltMotor.set, mr) then last.tilt[k] = nil end
          end
        end
      end
    end
    if winch then
      local w = round(cmd.winch * cfg.winchRPM)
      if w ~= last.winch then
        last.winch = w
        jobs[#jobs + 1] = function() if not pcall(winch.set, w) then last.winch = nil end end
      end
    end
    return jobs
  end

  local function draw(out, cmd)
    term.setCursorPos(1, 1); term.clear()
    local function line(t) print(t) end
    local modeName = ({ manuel = "manuel", auto = "otopilot", land = "inis", travel = "yolda" })[st.mode] or st.mode
    if st.mode == "travel" and st.goal and st.goal.kind == "follow" then modeName = "takip" end
    line(cfg.name .. "  " .. (st.armed and "[AKTIF]" or "[KAPALI]") .. " mod:" .. modeName)
    line(string.format("Irtifa %.1f hedef %s  Vz %+.1f", s.alt or 0,
      st.altHold and string.format("%.1f", st.altHold) or "-", s.vz or 0))
    line(string.format("Burun %+.1f Yatis %+.1f Donus %+.0f", s.pitch or 0, s.roll or 0, s.yawRate or 0))
    line(string.format("Hiz ileri %s yan %s  surukleme %.2f",
      s.vf and string.format("%+.1f", s.vf) or "-", s.vs and string.format("%+.1f", s.vs) or "-", cfg.dragK or 0))
    local r, t = {}, {}
    for _, k in ipairs(ORDER) do
      r[#r + 1] = string.format("%s%4d", k, round(out.rpm[k] or 0))
      t[#t + 1] = string.format("%s%+3d", k, round(out.tilt[k] or 0))
    end
    line("RPM  " .. table.concat(r, " "))
    line("Egim " .. table.concat(t, " "))
    line(string.format("Hover %.0f  I %+.0f  kanat %d%%  dongu %d ms", cfg.hoverRPM, st.iz or 0,
      round((st.auth or 1) * 100), round((st.loopDt or 0) * 1000)))
    -- denge: agirlik dengesizligini karsilamak icin tutulan RPM farki (+ = on/sag fazla)
    line(string.format("Denge on/arka %+d sag/sol %+d RPM  sonum:%s", round(st.ip or 0), round(st.ir or 0),
      st.gyroUsed and "gyro" or "aci farki"))
    if s.nav then line(string.format("Hedef %.0fm yon %+.0f", s.nav.dist, s.nav.bearing)) end
    if s.opt then
      local p = {}
      for _, d in ipairs({ { "down", "Yer" }, { "fwd", "On" }, { "back", "Arka" }, { "left", "Sol" }, { "right", "Sag" } }) do
        local v = s.opt[d[1]]
        if v ~= nil then p[#p + 1] = d[2] .. " " .. (v and string.format("%.0f", v) or "-") end
      end
      line("Optik: " .. table.concat(p, "  "))
    end
    if geo then
      line(string.format("Geo: %s, %s", ({ dunya = "dunya", plot = "plot (kapali)" })[cfg.geoMode or ""] or "denenecek",
        st.geoErr and ("hata " .. st.geoErr:sub(1, 20)) or (st.geo and (#st.geo.list .. " blok") or "taraniyor")))
    end
    if st.pos then
      line(string.format("Konum %d %d %d (%s) yon %s", round(st.pos.x), round(st.pos.y), round(st.pos.z),
        st.posSrc or "?", st.hdg and tostring(round(st.hdg)) or "?"))
    else
      line("Konum yok: " .. (({ gps_hatali = tostring(locBad()), gps_yok = "GPS cevap yok" })[st.posSrc or ""] or "?"))
    end
    line("")
    line("T kalk/in  KK acil  G oto  H eve don  J ev kaydet")
    line("Z/X vinc  L kayit" .. (logF and "* (kayitta)" or ""))
    line("WASD hareket  QE don  Space/Shift yuksek")
    if msg ~= "" then line("> " .. msg) end
  end

  -- konum ve yon: ayri bir dongude (bazi kaynaklar bir tick bekletir)
  local navBad = 0
  local function posLoop()
    local hist = {}
    while true do
      local ok, p, hdg, src = pcall(locate)
      local t = now()
      if ok and src then st.posSrc = src end
      -- CC: Sable yonu kesin verir; vermezse gyro + rota tahmini kullanilir
      st.hdgExact = ok and src == "cc_sable" and hdg ~= nil
      if ok and p then
        p.t = t
        st.pos = p
        -- yon: CC: Sable kesin verir; yoksa nav table veya gidilen rotadan tahmin
        if hdg and (st.hdgExact or not st.hdg) then st.hdg = hdg end
        hist[#hist + 1] = p
        while #hist > 1 and t - hist[1].t > 1.5 do table.remove(hist, 1) end
        local h0 = hist[1]
        if not st.hdgExact and t - h0.t >= 1 and s.vf and s.vf > 2 and math.abs(s.vs or 0) < 1
            and math.abs(s.yawRate or 0) < 5 then
          local dx, dz = p.x - h0.x, p.z - h0.z
          if (dx * dx + dz * dz) / ((t - h0.t) ^ 2) > 3 then
            local course = yawOf({ dx, 0, dz })
            if not st.hdg then
              st.hdg = course
            else
              local err = wrap180(course - st.hdg)
              if hdg and math.abs(err) > 60 then
                navBad = navBad + 1
                if navBad >= 3 then cfg.useNavHeading = false; msg = "Nav table yonu tutmuyor, rota kullaniliyor" end
              end
              st.hdg = wrap180(st.hdg + 0.3 * err)
            end
          end
        end
      elseif ok and hdg and not st.hdg then
        st.hdg = hdg
      end
      sleep(0.2)
    end
  end

  -- geo scanner: ayri dongude tarar (her tarama bir tick bekletir, arada bekleme suresi var).
  -- Ilk kez: yerdeyken bir tarama, drone 2+ blok yukselince bir tarama daha. Ikisi ayniysa
  -- tarayici plot alanini (drone'un kendisini) goruyordur: kullanilmaz.
  local function geoLoop()
    if not geo then while true do sleep(3600) end end
    local groundScan
    while true do
      local ok, res, err = pcall(geo.scan, cfg.geoRadius)
      if ok and type(res) == "table" then
        local sc = { t = now(), alt = s.alt, list = geoList(res),
          pos = st.pos and { x = st.pos.x, z = st.pos.z } or nil }
        st.geo, st.geoErr = sc, nil
        local onGround = not st.armed or st.takeoff ~= false
        if onGround then
          if #sc.list > 0 then groundScan = sc end
        elseif groundScan and sc.alt and groundScan.alt and sc.alt - groundScan.alt >= 2 then
          local same = M.geoSame(groundScan, sc)
          local mode = same and "plot" or "dunya"
          msg = same and string.format("Geo: sadece drone'u goruyor (%d blok), kullanilmiyor", #sc.list)
            or string.format("Geo: dunyayi goruyor (yerde %d, simdi %d blok), aktif", #groundScan.list, #sc.list)
          if cfg.geoMode ~= mode then cfg.geoMode = mode; saveTable(CFG_PATH, cfg) end
          groundScan = nil
        end
      else
        st.geoErr = tostring(ok and err or res)
      end
      sleep(0.5) -- bekleme suresi dolmadiysa scan hata verir, tekrar denenir
    end
  end

  local function controlLoop()
    local prev = now()
    local frame, sensorErr, hoverT, telT, stateT, trimT = 0, 0, 0, 0, 0, 0
    local out, cmd, primed, idle = { rpm = {}, tilt = {} }, currentCmd(), false, false
    while true do
      -- hicbir cagri tick beklemediyse bilgisayari kilitlememek icin bekle
      if idle then sleep(0.05) end
      local tA = now()
      -- bir onceki karenin motor komutlari, yeni sensor okumalariyla ayni tick'te gider
      local okS, errS = pcall(readSensors, primed and writeOutputs(out, cmd) or nil)
      local t = now()
      idle = t - tA < 0.025
      local dt = clamp(t - prev, 0.01, 0.5)
      prev = t
      st.loopDt = (st.loopDt or dt) + 0.1 * (dt - (st.loopDt or dt))
      cmd = currentCmd()
      if okS then
        sensorErr = 0
        if st.armed and st.altHold == nil and st.mode ~= "land" and cmd.up == 0 then st.altHold = s.alt end
        if st.mode == "land" and cmd.up > 0 then st.mode, st.landFastTo = "manuel", nil; msg = "Inis iptal" end

        -- yon tahmini gyro ile ilerler (konum gelene kadar)
        if st.hdg and not st.hdgExact then st.hdg = wrap180(st.hdg - s.yawRate * dt) end

        if st.mode == "travel" then
          if cmd.fwd ~= 0 or cmd.side ~= 0 or cmd.yaw ~= 0 or cmd.up ~= 0 then
            st.mode, st.goal = "manuel", nil; msg = "Yolculuk iptal (elle kumanda)"
          else
            local m, arrived = M.travel(cfg, st, s, cmd, now())
            if m then msg = m end
            if arrived then saveState() end
          end
        end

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

        -- optik sensor: yerden mesafe, engelden kacis
        local am = M.avoid(cfg, st, s, cmd)
        if am then msg = am end

        out = M.control(cfg, st, s, cmd, dt, L)
        primed = true
        if st.tipAbort then
          st.tipAbort = nil
          msg = "Kalkis iptal: devriliyordu, motorlar kesildi (kargo dengesiz / zemin?)"
          saveState()
        end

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
        -- agirlik dengesizligi (trim) ogrenme: havada, manevra yokken integralin tuttugu
        -- on/arka - sag/sol farki yavasca kaydedilir; sonraki kalkis bundan baslar
        if st.armed and st.mode ~= "land" and st.takeoff == false and st.ip and (st.levelB or 1) >= 1
            and math.abs(st.vfSp or 0) < 0.5 and math.abs(st.vsSp or 0) < 0.5 and math.abs(cmd.yaw) == 0 then
          trimT = trimT + dt
          if trimT > 1 then
            trimT = 0
            local sc = math.max(cfg.hoverRPM + (st.iz or 0), 20) / 100
            cfg.trimP = (cfg.trimP or 0) + 0.05 * (st.ip / sc - (cfg.trimP or 0))
            cfg.trimR = (cfg.trimR or 0) + 0.05 * (st.ir / sc - (cfg.trimR or 0))
          end
        else
          trimT = 0
        end
      else
        sensorErr = sensorErr + dt
        msg = "Sensor hatasi: " .. tostring(errS)
        if sensorErr > 3 and st.armed then
          if st.mode ~= "land" then st.mode, st.landT, st.landStill = "land", 0, 0 end
          msg = "Sensor yok -> yavasca alcaliyor: " .. tostring(errS)
          -- denge/irtifa bilgisi yok: kanatlar duz, pervaneler yavasca asili kalma hizinin
          -- biraz altina iner (pod'larin baglanti kopunca yaptigi gibi yumusak alcalis)
          local floor = 0.85 * cfg.hoverRPM
          for k, v in pairs(out.rpm) do
            if v > floor then out.rpm[k] = math.max(floor, v - 0.1 * cfg.hoverRPM * dt) end
            out.tilt[k] = 0
          end
        end
      end

      if okS then pcall(logRow, out, cmd) end

      frame = frame + 1
      if frame % 5 == 0 then draw(out, cmd) end
      if t - stateT > 1 then stateT = t; writeState() end
      if modem and t - telT > 0.25 then
        telT = t
        local tel = { t = "tel", name = cfg.name, armed = st.armed, mode = st.mode, alt = s.alt, vz = s.vz,
          gnd = s.opt and s.opt.down or nil,
          vf = s.vf, vs = s.vs, pitch = s.pitch, roll = s.roll, hold = st.altHold, msg = msg,
          dist = (st.mode == "travel" and st.goalDist) or (s.nav and s.nav.dist), rpm = out.rpm,
          pos = st.pos, goal = st.mode == "travel" and st.goal and st.goal.kind or nil }
        for id, at in pairs(remoteIds) do
          if t - at < 5 then rednet.send(id, tel, PROTO) else remoteIds[id] = nil end
        end
      end
    end
  end

  -- Ctrl+T sadece inputLoop'ta ele alinir. Diger donguler sleep() ile beklerken de
  -- "terminate" olayini alir ve normalde cokerdi (drone havada kontrolsuz kalirdi):
  -- ucus boyunca os.pullEvent, terminate'te hata vermeyen surumle degistirilir.
  local pullEvent = os.pullEvent
  os.pullEvent = os.pullEventRaw
  local crashErr
  while true do
    local ok, err = pcall(parallel.waitForAny, inputLoop, controlLoop, posLoop, geoLoop)
    if ok then break end
    -- program hatasi: havadaysa drone'u birakma, dongulere kaldigi yerden devam et
    pcall(function()
      if fs.exists("/drone.err") and fs.getSize("/drone.err") > 16 * 1024 then return end -- disk dolmasin
      local f = fs.open("/drone.err", "a")
      f.writeLine(string.format("[%.1f] %s", now(), tostring(err))); f.close()
    end)
    if not st.armed then crashErr = err; break end
    msg = "Hata (devam ediliyor): " .. tostring(err)
    sleep(0.05)
  end
  os.pullEvent = pullEvent
  logStop(nil, false)
  -- cikis (sadece yerdeyken): her seyi durdur
  for _, k in ipairs(ORDER) do
    local r = rt[k]
    if r.tiltMotor then pcall(r.tiltMotor.set, 0) end
    if r.speedMotor then pcall(r.speedMotor.set, 0) end
    if r.cfg.speed.pod then rednet.send(r.cfg.speed.pod, { t = "spd", v = 0 }, POD_PROTO) end
  end
  if winch then pcall(winch.set, 0) end
  estFold(now())
  for _, k in ipairs(ORDER) do estRpm[k] = 0 end
  writeState()
  saveTable(CFG_PATH, cfg)
  term.clear(); term.setCursorPos(1, 1)
  if crashErr then error("Drone programi hata verdi (/drone.err): " .. tostring(crashErr), 0) end
  print("Drone programi kapandi.")
end

-- ---------------------------------------------------------------- kanat sifirlama
-- Aci sensoru olmayan kanatlar zamanla biraz kayabilir: elle dik yapip sifirla.
local function trim()
  local cfg = loadCfg()
  local state = loadTable(STATE_PATH) or {}
  if state.armed then error("Drone ucuyor; once inin.", 0) end
  state.est = state.est or {}
  local any = false
  for _, k in ipairs(ORDER) do
    local c = cfg.corners[k]
    if c and c.tiltMotor then
      any = true
      term.clear(); term.setCursorPos(1, 1)
      print("Kose: " .. CORNERS[k].label)
      print("Sol/Sag ok: kanadi cevir (basili tut)")
      print("Enter: pervane dik, tamam")
      print("S: bu koseyi atla")
      while true do
        local _, key = os.pullEvent("key")
        if key == keys.left or key == keys.right then
          setRPM(c.tiltMotor, key == keys.right and 3 or -3); sleep(0.15); setRPM(c.tiltMotor, 0)
        elseif key == keys.enter then
          if c.swivel then c.zero = angleOf(c.swivel) else state.est[k] = 0 end
          break
        elseif key == keys.s then
          break
        end
      end
    end
  end
  if not any then print("Kanat motoru yok.") return end
  saveTable(STATE_PATH, state)
  saveTable(CFG_PATH, cfg)
  term.clear(); term.setCursorPos(1, 1)
  print("Kanatlar sifirlandi.")
end

-- ---------------------------------------------------------------- konum komutlari
-- drone konum : dronun konumunu nereden okudugunu gosterir
-- drone ev    : su anki yeri ev olarak kaydeder (H ile buraya doner)
local function locateCmd(saveHome)
  local cfg = loadCfg()
  openModem()
  local F = M.vectors(cfg.front)
  local altS = cfg.alt and peripheral.wrap(cfg.alt)
  local nav = cfg.nav and peripheral.wrap(cfg.nav)
  local locate, locBad = makeLocator(cfg, F, altS, nav)
  local p, hdg, src
  for _ = 1, 4 do
    p, hdg, src = locate()
    if p then break end
  end
  print("Kaynak : " .. (src or "yok"))
  if altS then print(string.format("Irtifa sensoru: %.1f", altS.getHeight())) end
  if not p then
    print("Konum alinamadi.")
    if src == "gps_hatali" then
      print("GPS yanlis yer veriyor: " .. tostring(locBad()))
    elseif src == "gps_yok" then
      print("GPS cevap vermiyor: modem acik mi, GPS")
      print("bilgisayarlari calisiyor/menzilde mi?")
    end
    print("Cozum: 'CC: Sable' modunu kurun (onerilen)")
    print("veya Astrocompass modu.")
    return
  end
  print(string.format("Konum : %.1f %.1f %.1f", p.x, p.y, p.z))
  print("On yonu: " .. (hdg and string.format("%.0f derece", hdg) or "bilinmiyor (ucarken bulunur)"))
  if saveHome then
    cfg.home = { x = p.x, y = altS and altS.getHeight() or p.y, z = p.z }
    saveTable(CFG_PATH, cfg)
    print("Ev olarak kaydedildi. H ile buraya doner.")
  end
end

-- ---------------------------------------------------------------- ayar komutu
-- drone ayar              : ayarlari listeler
-- drone ayar <ad> <deger> : bir ayari degistirir (ornek: drone ayar kdAtt 2)
local function tuneCmd(key, val)
  local cfg = loadCfg()
  if not key then
    local names = {}
    for k in pairs(DEFAULTS) do names[#names + 1] = k end
    table.sort(names, function(a, b) return a:lower() < b:lower() end)
    local lines = {}
    for _, k in ipairs(names) do
      local mark = cfg[k] ~= DEFAULTS[k] and ("  (varsayilan " .. tostring(DEFAULTS[k]) .. ")") or ""
      lines[#lines + 1] = k .. " = " .. tostring(cfg[k]) .. mark
    end
    lines[#lines + 1] = "Degistirmek: drone ayar <ad> <deger>"
    textutils.pagedPrint(table.concat(lines, "\n"))
    return
  end
  local state = loadTable(STATE_PATH) or {}
  if state.armed then error("Drone ucuyor; once inin.", 0) end
  local def = DEFAULTS[key]
  if def == nil then error("Bilinmeyen ayar: " .. key .. " ('drone ayar' ile listeleyin)", 0) end
  local v
  if val == "varsayilan" then v = def
  elseif type(def) == "boolean" then
    if val == "true" or val == "e" or val == "1" then v = true elseif val == "false" or val == "h" or val == "0" then v = false end
  else v = tonumber(val) end
  if v == nil then error("Gecersiz deger. Ornek: drone ayar " .. key .. " " .. tostring(def), 0) end
  print(key .. ": " .. tostring(cfg[key]) .. " -> " .. tostring(v))
  cfg[key] = v
  if not saveTable(CFG_PATH, cfg) then error("Kaydedilemedi (disk dolu?)", 0) end
end

-- ---------------------------------------------------------------- giris
if args[1] == "--lib" then return M end
if args[1] == "setup" then setup()
elseif args[1] == "sifirla" then trim()
elseif args[1] == "konum" then locateCmd(false)
elseif args[1] == "ev" then locateCmd(true)
elseif args[1] == "ayar" then tuneCmd(args[2], args[3])
elseif args[1] == "tara" then
  -- geo scanner denemesi: bir kez tarar, ozet yazar, listeyi /geoscan.txt'e kaydeder
  local cfg = loadCfg()
  if args[2] == "sifirla" then
    cfg.geoMode = nil; saveTable(CFG_PATH, cfg)
    print("Geo sonucu silindi; sonraki kalkista yeniden denenir.")
    return
  end
  local n = namesOfType("geoScanner")[1]
  if not n then error("Geo scanner bulunamadi (bilgisayara degiyor mu?)", 0) end
  local r = tonumber(args[2]) or cfg.geoRadius
  local res, err = peripheral.call(n, "scan", r)
  if type(res) ~= "table" then error("Tarama olmadi: " .. tostring(err) .. " (2 sn bekleyip tekrar)", 0) end
  local list = geoList(res)
  local f = fs.open("/geoscan.txt", "w")
  local names, below, minY, maxY = {}, false, 99, -99
  for _, b in ipairs(list) do
    f.writeLine(string.format("%d %d %d %s", b[1], b[2], b[3], b[4]))
    names[b[4]] = (names[b[4]] or 0) + 1
    minY, maxY = math.min(minY, b[2]), math.max(maxY, b[2])
    if b[1] == 0 and b[3] == 0 and b[2] < 0 and (not below or b[2] > below[2]) then below = b end
  end
  f.close()
  print(string.format("%s: yaricap %d, %d blok (hava haric), y %d..%d", n, r, #list, minY, maxY))
  print("Tam alti: " .. (below and string.format("%d blok asagida %s", -below[2], below[4]) or "bos"))
  local top = {}
  for k, v in pairs(names) do top[#top + 1] = { k, v } end
  table.sort(top, function(a, b) return a[2] > b[2] end)
  for i = 1, math.min(6, #top) do print(string.format("  %4d %s", top[i][2], top[i][1])) end
  print("Liste: /geoscan.txt  Simdiki sonuc: " .. (cfg.geoMode or "denenmedi"))
elseif args[1] == "engel" then
  local state = loadTable(STATE_PATH) or {}
  if state.armed then error("Drone ucuyor; once inin.", 0) end
  local cfg = loadCfg()
  setupOptical(cfg)
  if not saveTable(CFG_PATH, cfg) then error("Kaydedilemedi (disk dolu?)", 0) end
  print(#cfg.optical .. " optik sensor kaydedildi.")
else fly() end
