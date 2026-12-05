-- Hover Motoru - arac bilgisayari
-- CC:Tweaked + Create Aeronautics (Simulated) + Create: Avionics
--
-- Arac: 4 kose iticisi (nozzle, en yakin bloktan uzak iter -> araci yerden yuksekte tutar)
--       + 1 arka itici (sadece ileri / geri iter). Hepsi sabit, egilmez.
--       Her itici bir Rotation Speed Controller (veya creative motor) ile surulur: toplam 5.
-- Sensorler: Gimbal Sensor (denge), Velocity Sensor (hiz; ileri ve/veya yan eksende)
-- Iticiler / sensorler baska bir alt seviyedeyse (iple bagli platform vb.) oraya pod.lua
-- calisan kucuk bir bilgisayar konur; ana bilgisayar onlari ender modemle surer.
--
-- Kullanim:
--   hover setup   -> sensorleri bulur, 5 iticiyi tek tek calistirip yerlerini sorar
--   hover         -> surus programi (klavye veya tablet ile)
--   hover ayar    -> ayarlari listele / degistir (hover ayar maxBank 8)
--
-- Yon verme: govde yana yatirilir. Saga icin sag kose iticileri (en cok on-sag) yavaslar,
-- sol taraf hizlanir; itki saga egilir ve arac saga kayar / burnu saga doner.

local args = { ... }

local CFG_PATH = "/hover.cfg"
local STATE_PATH = "/hover.state"
local PROTO = "hover_motor"
local POD_PROTO = "hover_motor_pod"

local CORNERS = {
  fl = { x = -1, y = 1, label = "on-sol" },
  fr = { x = 1, y = 1, label = "on-sag" },
  bl = { x = -1, y = -1, label = "arka-sol" },
  br = { x = 1, y = -1, label = "arka-sag" },
}
local ORDER = { "fl", "fr", "bl", "br" }
local FRONT = { north = { 0, 0, -1 }, south = { 0, 0, 1 }, east = { 1, 0, 0 }, west = { -1, 0, 0 } }

local DEFAULTS = {
  baseRPM = 96,      -- kose iticilerinin taban hizi (yerden yukseklik). Space/Shift ile degisir, saklanir
  minBase = 16, maxRPM = 256,
  baseRate = 24,     -- Space/Shift basiliyken taban hiz degisimi (RPM/sn)
  spinUp = 3,        -- calistirinca iticilerin tam hiza cikma suresi (sn)
  spinDown = 3,      -- durdurunca yavaslayarak inme suresi (sn)
  -- denge (taban 100 RPM icin, RPM / derece)
  kpAtt = 1.5, kdAtt = 0.6, kiAtt = 0.6, iAttMax = 40,
  maxCorr = 60,      -- denge duzeltmesi en fazla (RPM, taban 100 icin)
  trimP = 0, trimR = 0, -- ogrenilen agirlik dengesizligi (on/arka, sag/sol), surus sonunda saklanir
  -- yon verme
  maxBank = 8,       -- A/D tam basiliyken govdenin yana yatma acisi (derece)
  steerRPM = 30,     -- A/D tam basiliyken dogrudan uygulanan sag/sol hiz farki (RPM, taban 100 icin)
  bankRate = 20,     -- yatma acisi en fazla bu hizla degisir (derece/sn)
  frontBias = 0.5,   -- yatirma duzeltmesinin on iticilere fazladan payi (0 = esit, 1 = sadece on)
  kSide = 2,         -- yan hiz sensoru varsa: tus birakilinca yana kaymayi durdurma (derece / m/s)
  steerSign = 1,     -- A/D ters calisiyorsa -1
  -- ileri / geri (arka itici)
  rearMax = 256,     -- arka iticinin en yuksek hizi (RPM)
  maxSpeed = 12,     -- tam gazda hedef hiz (m/s), ileri hiz sensoru varsa
  reverseFrac = 0.5, -- geri giderken hizin bu orani
  accel = 4,         -- hedef hiz en fazla bu hizla degisir (m/s^2)
  kFF = 12,          -- hedef hiz -> arka itici RPM on beslemesi (RPM / m/s)
  kpV = 25, kiV = 8, iVMax = 128,
}

-- ---------------------------------------------------------------- yardimcilar
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function round(v) return v >= 0 and math.floor(v + 0.5) or -math.floor(-v + 0.5) end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function now() return os.clock() end

local function loadTable(path)
  if not fs.exists(path) then return nil end
  local f = fs.open(path, "r"); local d = f.readAll(); f.close()
  return textutils.unserialize(d)
end
local function saveTable(path, t)
  return pcall(function()
    local f = fs.open(path, "w")
    if not f then error("acilamadi") end
    f.write(textutils.serialize(t)); f.close()
  end)
end
local function loadCfg()
  local cfg = loadTable(CFG_PATH) or {}
  for k, v in pairs(DEFAULTS) do if cfg[k] == nil then cfg[k] = v end end
  cfg.corners = cfg.corners or {}
  if type(cfg.gimbal) == "string" then cfg.gimbal = { name = cfg.gimbal } end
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
local function setRPM(name, rpm) peripheral.call(name, motorFn(name), round(clamp(rpm, -256, 256))) end

local function vectors(front)
  local f = FRONT[front] or FRONT.north
  return f, { -f[3], 0, f[1] } -- on, sag (yukaridan bakinca saat yonunde 90)
end
-- pitch: burun yukari +, roll: sag taraf asagi + (derece)
local function attitude(g, F, R)
  local gl = math.sqrt(dot(g, g))
  if gl < 1e-6 then return 0, 0 end
  local u = { -g[1] / gl, -g[2] / gl, -g[3] / gl }
  return math.deg(math.asin(clamp(dot(F, u), -1, 1))), math.deg(math.asin(clamp(-dot(R, u), -1, 1)))
end

-- ---------------------------------------------------------------- kontrol
-- s: {pitch, roll, vf, vs} (vf/vs nil olabilir; s.ok=false ise gimbal okunamadi)
-- cmd: {thr, turn, up} (-1..1)
-- donus: out.rpm[k] (kose itki RPM'i, isaretsiz), out.rear (isaretli: + ileri)
local function control(cfg, st, s, cmd, dt)
  local out = { rpm = {}, rear = 0 }
  if not st.armed then
    for _, k in ipairs(ORDER) do out.rpm[k] = 0 end
    st.lift, st.bank, st.vSp, st.iV, st.fdP, st.fdR, st.prevP = 0, 0, 0, 0, 0, 0, nil
    return out
  end
  st.fdP, st.fdR, st.lift = st.fdP or 0, st.fdR or 0, st.lift or 0
  -- calistirma / durdurma rampasi
  if st.stopping then
    st.lift = st.lift - dt / math.max(cfg.spinDown, 0.1)
    if st.lift <= 0 then st.lift, st.armed, st.stopping = 0, false, false end
  else
    st.lift = math.min(1, (st.lift or 0) + dt / math.max(cfg.spinUp, 0.1))
  end
  -- taban hiz (yukseklik)
  if cmd.up ~= 0 and not st.stopping then
    cfg.baseRPM = clamp(cfg.baseRPM + cmd.up * cfg.baseRate * dt, cfg.minBase, cfg.maxRPM)
  end
  local base = cfg.baseRPM
  local scale = base / 100
  st.iP = st.iP or cfg.trimP / math.max(scale, 0.1)
  st.iR = st.iR or cfg.trimR / math.max(scale, 0.1)

  local turn = clamp(cmd.turn * (cfg.steerSign or 1), -1, 1)
  local corrP, corrR = 0, 0
  if s.ok then
    -- aci hizi (iki olcum farki, suzulmus)
    if st.prevP and dt > 0 then
      local a = clamp(dt / 0.15, 0, 1)
      st.fdP = st.fdP + a * ((s.pitch - st.prevP) / dt - st.fdP)
      st.fdR = st.fdR + a * ((s.roll - st.prevR) / dt - st.fdR)
    end
    st.prevP, st.prevR = s.pitch, s.roll
    -- hedef yatis: tus varsa ona yatir, yoksa yan kaymayi durdur
    local bankTarget
    if math.abs(turn) > 0.05 then bankTarget = turn * cfg.maxBank
    elseif s.vs then bankTarget = clamp(-cfg.kSide * s.vs, -cfg.maxBank, cfg.maxBank)
    else bankTarget = 0 end
    local step = cfg.bankRate * dt
    st.bank = (st.bank or 0) + clamp(bankTarget - (st.bank or 0), -step, step)
    local eP, eR = 0 - s.pitch, st.bank - s.roll
    -- agirlik dengesizligi: sadece duz giderken ogren (yon verirken degil)
    if st.lift >= 1 and math.abs(turn) < 0.05 then
      st.iP = clamp(st.iP + cfg.kiAtt * eP * dt, -cfg.iAttMax, cfg.iAttMax)
      st.iR = clamp(st.iR + cfg.kiAtt * eR * dt, -cfg.iAttMax, cfg.iAttMax)
    end
    corrP = clamp(cfg.kpAtt * eP - cfg.kdAtt * st.fdP + st.iP, -cfg.maxCorr, cfg.maxCorr) * scale
    corrR = clamp(cfg.kpAtt * eR - cfg.kdAtt * st.fdR + st.iR, -cfg.maxCorr, cfg.maxCorr) * scale
  else
    st.prevP = nil
  end
  -- yon verme on beslemesi: sag icin sag iticiler (en cok on-sag) dogrudan yavaslar
  corrR = corrR + turn * cfg.steerRPM * scale
  -- corrP>0: burnu kaldir (on hizlan, arka yavasla). corrR>0: saga yatir (sag yavasla, sol hizlan)
  local fb = clamp(cfg.frontBias, 0, 1)
  for _, k in ipairs(ORDER) do
    local c = CORNERS[k]
    local w = c.y > 0 and (1 + fb) or (1 - fb)
    local r = base + c.y * corrP / 2 - c.x * corrR * w / 2
    out.rpm[k] = clamp(r, 0, cfg.maxRPM) * st.lift
  end

  -- arka itici: ileri / geri
  local thr = clamp(cmd.thr, -1, 1)
  if st.stopping or st.lift < 1 or not s.ok then thr = 0 end
  if s.vf then
    local target = thr * cfg.maxSpeed * (thr < 0 and cfg.reverseFrac or 1)
    local step = cfg.accel * dt
    st.vSp = (st.vSp or 0) + clamp(target - (st.vSp or 0), -step, step)
    local err = st.vSp - s.vf
    if thr == 0 and math.abs(s.vf) < 0.3 then
      st.iV = (st.iV or 0) * 0.9 -- durdu: itme
      out.rear = 0
    else
      st.iV = clamp((st.iV or 0) + cfg.kiV * err * dt, -cfg.iVMax, cfg.iVMax)
      out.rear = cfg.kFF * st.vSp + cfg.kpV * err + st.iV
    end
  else
    out.rear = thr * cfg.rearMax * (thr < 0 and cfg.reverseFrac or 1)
  end
  out.rear = clamp(out.rear, -cfg.rearMax, cfg.rearMax)
  return out
end

-- ---------------------------------------------------------------- kurulum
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

-- Pod: ana bilgisayarin goremedigi alt seviyedeki (iple bagli platform vb.) kontrolcu ve
-- sensorleri ender modemle suren kucuk bilgisayar (pod.lua). Bir motor/sensor referansi:
-- { name = "...", pod = <pod ID veya nil (yerel)> }
local function refLabel(r) return (r.pod and ("pod#" .. r.pod .. ":") or "") .. r.name end

local function findPods()
  local pods = {}
  rednet.broadcast({ t = "ping" }, POD_PROTO)
  local stop = os.startTimer(1.5)
  while true do
    local e, a, b, c = os.pullEvent()
    if e == "timer" and a == stop then break end
    if e == "rednet_message" and c == POD_PROTO and type(b) == "table" and b.t == "pong" then
      if b.master == nil or b.master == os.getComputerID() then pods[a] = b
      else print("Pod #" .. a .. " baska araca bagli, atlandi (pod'da 'pod reset').") end
    end
  end
  return pods
end

local function setup()
  term.clear(); term.setCursorPos(1, 1)
  print("=== Hover Motoru Kurulum ===")
  local cfg = loadCfg()
  if not openModem() then
    print("UYARI: kablosuz/ender modem yok; tablet ve pod'lar calismaz.")
  end
  -- yerel kontrolculer + pod'lardakiler
  local cands = {}
  for _, m in ipairs(motorNames()) do pcall(setRPM, m, 0); cands[#cands + 1] = { name = m } end
  local pods = rednet.isOpen() and findPods() or {}
  local podIds = {}
  for id in pairs(pods) do podIds[#podIds + 1] = id end
  table.sort(podIds)
  for _, id in ipairs(podIds) do
    rednet.send(id, { t = "bind" }, POD_PROTO) -- pod bu araca baglanir, motorlarini 0'a ceker
    for _, m in ipairs(pods[id].motors or {}) do cands[#cands + 1] = { name = m, pod = id } end
  end
  print(#cands .. " hiz kontrolcusu (" .. #podIds .. " pod), hepsi 0 RPM.")

  -- gimbal: yerel ya da pod'da. Birden coksa iticilerin oldugu seviyedeki secilmeli
  local gims = {}
  for _, n in ipairs(namesOfType("gimbal_sensor")) do gims[#gims + 1] = { name = n } end
  for _, id in ipairs(podIds) do if pods[id].gimbal then gims[#gims + 1] = { name = "gimbal", pod = id } end end
  if #gims == 0 then
    error("Gimbal sensor gerekli (bu bilgisayarin ya da bir pod'un seviyesinde, kabloyla bagli).", 0)
  end
  local gi = 1
  if #gims > 1 then
    print("Birden cok gimbal var. KOSE ITICILERININ oldugu")
    print("seviyedekini secin:")
    for i, g in ipairs(gims) do print("  " .. i .. ") " .. refLabel(g)) end
    repeat gi = tonumber(ask("Gimbal", 1)) until gi and gims[gi]
  end
  cfg.gimbal = gims[gi]
  print("Gimbal : " .. refLabel(cfg.gimbal))

  print("")
  print("Araci monte ettiginiz (assemble) anda ON tarafi")
  print("hangi yone bakiyordu? (F3 ekraninda Facing)")
  cfg.front = askChoice("On yonu", { "north", "south", "east", "west" }, cfg.front or "north")
  -- sensoru olan her pod seviyesinin on yonu (genelde ayni)
  cfg.podFront = {}
  local function frontOf(pod)
    if not pod then return cfg.front end
    if not cfg.podFront[pod] then
      cfg.podFront[pod] = askChoice("Pod #" .. pod .. " seviyesinin ON yonu", { "north", "south", "east", "west" }, cfg.front)
    end
    return cfg.podFront[pod]
  end
  cfg.gimbal.front = frontOf(cfg.gimbal.pod)

  cfg.velF, cfg.velS = nil, nil
  local idx = { x = 1, y = 2, z = 3 }
  local vs = {}
  for _, n in ipairs(namesOfType("velocity_sensor")) do
    vs[#vs + 1] = { name = n, axis = tostring(peripheral.call(n, "getAxis")):lower() }
  end
  for _, id in ipairs(podIds) do
    for _, v in ipairs(pods[id].vel or {}) do vs[#vs + 1] = { name = v.name, axis = v.axis, pod = id } end
  end
  for _, v in ipairs(vs) do
    local F, R = vectors(frontOf(v.pod))
    local i = idx[v.axis]
    if i and F[i] ~= 0 and not cfg.velF then cfg.velF = { name = v.name, pod = v.pod, sign = F[i] }
    elseif i and R[i] ~= 0 and not cfg.velS then cfg.velS = { name = v.name, pod = v.pod, sign = R[i] } end
  end
  print("Hiz sensoru ileri: " .. (cfg.velF and refLabel(cfg.velF) or "YOK") ..
    ", yan: " .. (cfg.velS and refLabel(cfg.velS) or "YOK"))
  if not cfg.velF then print("  (ileri sensor yok: W/S arka iticiyi dogrudan surer)") end
  if not cfg.velS then print("  (yan sensor yok: birakinca yana kayabilir)") end

  print("")
  print("Arac YERDE olmali. Her kontrolcu cevap verene")
  print("kadar 48 RPM ile 3 sn donup 1.5 sn duracak.")
  print("Enter...")
  read()
  local function set(ref, v)
    if ref.pod then rednet.send(ref.pod, { t = "spd", v = { [ref.name] = v } }, POD_PROTO)
    else pcall(setRPM, ref.name, v) end
  end
  cfg.corners, cfg.rear = {}, nil
  for i, ref in ipairs(cands) do
    local function pulse()
      while true do
        for _ = 1, 3 do set(ref, 48); sleep(1) end -- pod'a saniyede bir tekrar (yoksa yavaslar)
        set(ref, 0); sleep(1.5)
      end
    end
    print("")
    print(("Kontrolcu %d/%d (%s)"):format(i, #cands, refLabel(ref)))
    print("  1=on-sol 2=on-sag 3=arka-sol 4=arka-sag")
    print("  5=ARKA itici  0=hicbiri")
    local n
    repeat n = tonumber(ask("Hangi itici calisti?", nil, pulse)) until n and n >= 0 and n <= 5
    set(ref, 0)
    if n >= 1 and n <= 4 then
      local k = ORDER[n]
      local sign = askYes("Itki araci YUKARI kaldiran yonde mi?", true, pulse) and 1 or -1
      cfg.corners[k] = { motor = ref.name, pod = ref.pod, sign = sign }
      print("  -> " .. CORNERS[k].label .. " tamam")
    elseif n == 5 then
      local sign = askYes("Araci ILERI mi itiyor?", true, pulse) and 1 or -1
      cfg.rear = { motor = ref.name, pod = ref.pod, sign = sign }
      print("  -> arka itici tamam")
    end
    set(ref, 0)
  end

  print("")
  local ids = ask("Tablet ID'leri (virgulle, bos=herkes)", "")
  cfg.pilots = {}
  for id in ids:gmatch("%d+") do cfg.pilots[#cfg.pilots + 1] = tonumber(id) end
  cfg.name = ask("Arac adi", cfg.name or ("hover" .. os.getComputerID()))

  local ok = cfg.rear ~= nil
  if not cfg.rear then print("EKSIK: arka itici") end
  for _, k in ipairs(ORDER) do
    if not cfg.corners[k] then ok = false; print("EKSIK: " .. CORNERS[k].label) end
  end
  saveTable(CFG_PATH, cfg)
  saveTable(STATE_PATH, { armed = false })
  print(ok and "Kurulum kaydedildi. 'hover' ile baslatin." or "Kaydedildi ama eksik itici var; calismaz.")
end

-- ---------------------------------------------------------------- surus
local function drive()
  local cfg = loadCfg()
  if not cfg.gimbal then error("Once 'hover setup' calistirin.", 0) end
  if not cfg.rear then error("Kurulum eksik: arka itici. 'hover setup'", 0) end
  for _, k in ipairs(ORDER) do
    if not cfg.corners[k] then error("Kurulum eksik: " .. k .. ". 'hover setup'", 0) end
  end
  openModem()
  local F, R = vectors(cfg.gimbal.front or cfg.front)
  local function wrapLocal(ref) return ref and not ref.pod and peripheral.wrap(ref.name) or nil end
  local gimbal = wrapLocal(cfg.gimbal)
  local velF, velS = wrapLocal(cfg.velF), wrapLocal(cfg.velS)
  if not cfg.gimbal.pod and not gimbal then error("Gimbal sensore ulasilamiyor (avionics controller / kablo?)", 0) end
  -- kullanilan pod'lar ve onlardan gelen son sensor verisi
  local podUsed, podSens = {}, {}
  local function usePod(ref) if ref and ref.pod then podUsed[ref.pod] = true end end
  usePod(cfg.gimbal); usePod(cfg.velF); usePod(cfg.velS); usePod(cfg.rear)
  for _, k in ipairs(ORDER) do usePod(cfg.corners[k]) end
  if next(podUsed) and not rednet.isOpen() then error("Pod'lar icin ender modem gerekli.", 0) end
  local function podFresh(id) return podSens[id] and now() - podSens[id].at < 0.6 end

  local st = { armed = false }
  local saved = loadTable(STATE_PATH)
  local msg = ""
  if saved and saved.armed then
    st.armed, st.lift = true, 1 -- yeniden baslatma: calisir halde devam
    msg = "Yeniden baslatildi"
  end
  local function saveState()
    saveTable(STATE_PATH, { armed = st.armed and not st.stopping })
  end
  local function saveLearned()
    local scale = cfg.baseRPM / 100
    if st.iP then cfg.trimP = st.iP * scale; cfg.trimR = st.iR * scale end
    st.iP, st.iR = nil, nil
    saveTable(CFG_PATH, cfg)
  end

  -- motor yazma: yerelde sadece degisince (ve saniyede bir yenile); pod'lara her karede toplu
  local sent, sentAt = {}, {}
  local function writer(name, rpm, t)
    rpm = round(rpm)
    if sent[name] == rpm and t - (sentAt[name] or 0) < 1 then return nil end
    sent[name], sentAt[name] = rpm, t
    return function() pcall(setRPM, name, rpm) end
  end
  local function allMotors(o)
    local list = {}
    for _, k in ipairs(ORDER) do local c = cfg.corners[k]; list[#list + 1] = { c, (o.rpm[k] or 0) * c.sign } end
    list[#list + 1] = { cfg.rear, (o.rear or 0) * cfg.rear.sign }
    return list
  end
  local function stopAll()
    local batch = {}
    for _, m in ipairs(allMotors({ rpm = {}, rear = 0 })) do
      local c = m[1]
      if c.pod then batch[c.pod] = batch[c.pod] or {}; batch[c.pod][c.motor] = 0
      else pcall(setRPM, c.motor, 0) end
    end
    for id, v in pairs(batch) do rednet.send(id, { t = "spd", v = v }, POD_PROTO) end
  end

  local s, out = { ok = false }, { rpm = {}, rear = 0 }
  local badSince
  local function frameIO(t)
    local jobs, r = {}, {}
    if gimbal then jobs[#jobs + 1] = function()
      local ok, g = pcall(gimbal.getGravity)
      if ok and type(g) == "table" and type(g[1]) == "number" then r.g = g end
    end end
    if velF then jobs[#jobs + 1] = function()
      local ok, v = pcall(velF.getVelocity); if ok and type(v) == "number" then r.vf = v end
    end end
    if velS then jobs[#jobs + 1] = function()
      local ok, v = pcall(velS.getVelocity); if ok and type(v) == "number" then r.vs = v end
    end end
    local batch = {}
    for _, m in ipairs(allMotors(out)) do
      local c, rpm = m[1], m[2]
      if c.pod then batch[c.pod] = batch[c.pod] or {}; batch[c.pod][c.motor] = round(rpm)
      else
        local j = writer(c.motor, rpm, t)
        if j then jobs[#jobs + 1] = j end
      end
    end
    for id, v in pairs(batch) do rednet.send(id, { t = "spd", v = v }, POD_PROTO) end
    if #jobs > 0 then parallel.waitForAll(table.unpack(jobs)) end
    -- pod'daki sensorler: son gelen veri (taze ise)
    local function fromPod(ref)
      if not (ref and ref.pod and podFresh(ref.pod)) then return nil end
      local p = podSens[ref.pod]
      if ref == cfg.gimbal then return type(p.g) == "table" and type(p.g[1]) == "number" and p.g or nil end
      local v = type(p.vel) == "table" and p.vel[ref.name]
      return type(v) == "number" and v or nil
    end
    if cfg.gimbal.pod then r.g = fromPod(cfg.gimbal) end
    if cfg.velF and cfg.velF.pod then r.vf = fromPod(cfg.velF) end
    if cfg.velS and cfg.velS.pod then r.vs = fromPod(cfg.velS) end
    s.vf = r.vf and r.vf * cfg.velF.sign or nil
    s.vs = r.vs and r.vs * cfg.velS.sign or nil
    if r.g then
      s.pitch, s.roll = attitude(r.g, F, R)
      s.ok, badSince = true, nil
    else
      badSince = badSince or t
      s.ok = false
    end
    -- itici pod'u koptu mu?
    s.podLost = nil
    for id in pairs(podUsed) do
      if not podFresh(id) then s.podLost = id end
    end
  end

  -- girdiler
  local held, remote, remoteAt, remoteIds, killAt = {}, nil, 0, {}, -10
  local KEYMAP = {
    [keys.w] = { "thr", 1 }, [keys.s] = { "thr", -1 },
    [keys.d] = { "turn", 1 }, [keys.a] = { "turn", -1 },
    [keys.space] = { "up", 1 }, [keys.leftShift] = { "up", -1 },
  }
  local function allowed(id)
    if not cfg.pilots or #cfg.pilots == 0 then return true end
    for _, p in ipairs(cfg.pilots) do if p == id then return true end end
    return false
  end
  local function act(a)
    if a == "arm" then
      if not st.armed or st.stopping then
        st.armed, st.stopping, st.lift = true, false, st.lift or 0
        msg = "Calisiyor"
      else
        st.stopping = true
        msg = "Duruyor..."
      end
      saveState()
    elseif a == "kill" then
      local t = now()
      if t - killAt < 1.5 then
        st.armed, st.stopping, st.lift = false, false, 0
        msg = "ACIL DURDURMA"
        saveState()
      else
        msg = "Acil durdurma icin tekrar K"
      end
      killAt = t
    end
  end
  local function command()
    local c = { thr = 0, turn = 0, up = 0 }
    for k in pairs(held) do local m = KEYMAP[k]; c[m[1]] = c[m[1]] + m[2] end
    if remote and now() - remoteAt < 1 then
      c.thr = c.thr + (tonumber(remote.thr) or 0)
      c.turn = c.turn + (tonumber(remote.turn) or 0)
      c.up = c.up + (tonumber(remote.up) or 0)
    end
    c.thr, c.turn, c.up = clamp(c.thr, -1, 1), clamp(c.turn, -1, 1), clamp(c.up, -1, 1)
    return c
  end

  local function draw()
    term.setBackgroundColor(colors.black); term.clear(); term.setCursorPos(1, 1)
    print("Hover: " .. tostring(cfg.name))
    print((st.armed and (st.stopping and "DURUYOR" or "CALISIYOR") or "KAPALI") ..
      string.format("  taban %d RPM", round(cfg.baseRPM)))
    if s.ok then print(string.format("Burun %+.1f  Yatis %+.1f (hedef %+.1f)", s.pitch, s.roll, st.bank or 0))
    else print("Gimbal okunamiyor!") end
    print(string.format("Hiz ileri %s  yan %s",
      s.vf and string.format("%+.1f", s.vf) or "-", s.vs and string.format("%+.1f", s.vs) or "-"))
    print(string.format("OS %3d OS %3d  arka %+4d", round(out.rpm.fl or 0), round(out.rpm.fr or 0), round(out.rear or 0)))
    print(string.format("AS %3d AS %3d", round(out.rpm.bl or 0), round(out.rpm.br or 0)))
    print("")
    print("W/S ileri-geri  A/D sol-sag")
    print("Space/Shift yukari-asagi")
    print("T calistir/durdur  K K acil")
    if s.podLost then print("Pod #" .. s.podLost .. " baglanti yok!") end
    if msg ~= "" then print("> " .. msg) end
  end

  local podLostAt
  local function controlLoop()
    local last = now()
    local lastDraw, lastTel = 0, 0
    while true do
      local t = now()
      local dt = clamp(t - last, 0, 0.5)
      last = t
      frameIO(t)
      if badSince and t - badSince > 3 and st.armed and not st.stopping then
        st.stopping = true
        msg = "Gimbal okunamiyor: duruyor"
        saveState()
      end
      if s.podLost then
        podLostAt = podLostAt or t
        if t - podLostAt > 2 and st.armed and not st.stopping then
          st.stopping = true
          msg = "Pod #" .. s.podLost .. " baglantisi yok: duruyor"
          saveState()
        end
      else podLostAt = nil end
      local wasArmed = st.armed
      local cmd = command()
      local ok, res = pcall(control, cfg, st, s, cmd, dt)
      if ok then out = res else
        msg = "Hata: " .. tostring(res)
        pcall(function() local f = fs.open("/hover.err", "a"); f.writeLine(tostring(res)); f.close() end)
      end
      if wasArmed and not st.armed then saveLearned(); saveState() end
      if t - lastTel > 0.2 then
        lastTel = t
        local tel = { t = "tel", name = cfg.name, armed = st.armed, stopping = st.stopping, base = cfg.baseRPM,
          pitch = s.pitch, roll = s.roll, ok = s.ok, vf = s.vf, vs = s.vs, rpm = out.rpm, rear = out.rear, msg = s.podLost and ("Pod #" .. s.podLost .. " baglanti yok") or msg,
          thr = cmd.thr }
        for id, at in pairs(remoteIds) do
          if t - at < 5 then rednet.send(id, tel, PROTO) else remoteIds[id] = nil end
        end
      end
      if t - lastDraw > 0.3 then lastDraw = t; draw() end
      -- her karede mutlaka bekle ("Too long without yielding" olmasin)
      if now() - t < 0.05 then sleep(0.05) else os.queueEvent("hover_yield"); os.pullEvent("hover_yield") end
    end
  end

  local function inputLoop()
    while true do
      local e, a, b, c = os.pullEventRaw()
      if e == "terminate" then
        if st.armed then msg = "Calisirken kapatilamaz: once T ile durdurun"
        else error("Terminated", 0) end
      elseif e == "key" and not b then
        if KEYMAP[a] then held[a] = true
        elseif a == keys.t then act("arm")
        elseif a == keys.k then act("kill") end
      elseif e == "key_up" then held[a] = nil
      elseif e == "rednet_message" and c == POD_PROTO and podUsed[a] and type(b) == "table" and b.t == "sens" then
        podSens[a] = { g = b.g, vel = b.vel, at = now() }
      elseif e == "rednet_message" and c == PROTO and type(b) == "table" and allowed(a) then
        if b.t == "find" then rednet.send(a, { t = "here", name = cfg.name }, PROTO)
        elseif b.t == "cmd" then remote, remoteAt, remoteIds[a] = b, now(), now()
        elseif b.t == "act" then remoteIds[a] = now(); act(b.a) end
      end
    end
  end

  local ok, err = pcall(parallel.waitForAny, controlLoop, inputLoop)
  stopAll() -- program biterken her seyi durdur
  if not ok then error(err, 0) end
end

-- ---------------------------------------------------------------- ayar
local function settings()
  local cfg = loadCfg()
  local key, val = args[2], args[3]
  if not key then
    local ks = {}
    for k in pairs(DEFAULTS) do ks[#ks + 1] = k end
    table.sort(ks)
    local lines = {}
    for _, k in ipairs(ks) do lines[#lines + 1] = k .. " = " .. tostring(cfg[k]) end
    textutils.pagedPrint(table.concat(lines, "\n"))
    return
  end
  if DEFAULTS[key] == nil then error("Bilinmeyen ayar: " .. key, 0) end
  if val == "varsayilan" then cfg[key] = DEFAULTS[key]
  elseif type(DEFAULTS[key]) == "number" then cfg[key] = tonumber(val) or error("Sayi girin", 0)
  else cfg[key] = (val == "true") end
  saveTable(CFG_PATH, cfg)
  print(key .. " = " .. tostring(cfg[key]))
end

if args[1] == "__test" then return { control = control, attitude = attitude, vectors = vectors, DEFAULTS = DEFAULTS, drive = drive }
elseif args[1] == "setup" then setup()
elseif args[1] == "ayar" then settings()
elseif args[1] == nil then
  local ok, err = pcall(drive)
  if not ok then
    -- beklenmeyen hata: iticileri durdurmaya calis
    local cfg = loadTable(CFG_PATH) or {}
    -- (pod'lar komut gelmeyince kendiliginden yavaslar)
    for _, c in pairs(cfg.corners or {}) do if not c.pod then pcall(setRPM, c.motor, 0) end end
    if cfg.rear and not cfg.rear.pod then pcall(setRPM, cfg.rear.motor, 0) end
    error(err, 0)
  end
else
  print("Kullanim: hover | hover setup | hover ayar [ad deger]")
end
