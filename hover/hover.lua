-- Hover Motoru - arac bilgisayari
-- CC:Tweaked + Create Aeronautics (Simulated) + Create: Avionics
--
-- Arac: 3 sabit itici, her biri bir Rotation Speed Controller (veya creative motor) ile surulur:
--   * YUKARI itici (nozzle, en yakin bloktan uzak iter -> araci yerden yuksekte tutar)
--   * ILERI / GERI itici
--   * SAG / SOL itici (burunda: araci saga / sola dondurur)
--   * TAKLA itici (istege bagli, burnun saginda): Q ile araci ters / duz cevirir
-- Sensorler (hepsi istege bagli):
--   * Velocity Sensor ileri eksende: W/S hedef hiza gider, birakinca fren yapar
--   * Gimbal Sensor: A/D birakilinca donmeyi durdurur, takla icin hangi tarafin ustte oldugunu olcer
-- Iticiler / sensorler baska bir alt seviyedeyse (iple bagli platform vb.) oraya pod.lua
-- calisan kucuk bir bilgisayar konur; ana bilgisayar onlari ender modemle surer.
--
-- Kullanim:
--   hover setup   -> sensorleri bulur, iticileri tek tek calistirip ne oldugunu sorar
--   hover         -> surus programi (klavye veya tablet ile)
--   hover ayar    -> ayarlari listele / degistir (hover ayar sideMax 200)

local args = { ... }

local CFG_PATH = "/hover.cfg"
local STATE_PATH = "/hover.state"
local PROTO = "hover_motor"
local POD_PROTO = "hover_motor_pod"

local THRUSTERS = {
  lift = { label = "yukari itici", q = "Araci YUKARI mi kaldiriyor?" },
  fwd = { label = "ileri/geri itici", q = "Araci ILERI mi itiyor?" },
  side = { label = "sag/sol itici", q = "Burnu (araci) SAGA mi itiyor?" },
  flip = { label = "takla itici", q = "Burnun sag tarafini YUKARI mi itiyor?" },
}
local ORDER = { "lift", "fwd", "side", "flip" }
local REQUIRED = { "lift", "fwd", "side" } -- takla itici istege bagli
local FRONT = { north = { 0, 0, -1 }, south = { 0, 0, 1 }, east = { 1, 0, 0 }, west = { -1, 0, 0 } }

local DEFAULTS = {
  baseRPM = 96,      -- yukari iticinin hizi (yerden yukseklik). Space/Shift ile degisir, saklanir
  minBase = 16, maxRPM = 256,
  baseRate = 24,     -- Space/Shift basiliyken hiz degisimi (RPM/sn)
  spinUp = 3,        -- calistirinca yukari iticinin tam hiza cikma suresi (sn)
  spinDown = 3,      -- durdurunca yavaslayarak inme suresi (sn)
  -- ileri / geri
  fwdMax = 256,      -- ileri/geri iticinin en yuksek hizi (RPM)
  maxSpeed = 12,     -- tam gazda hedef hiz (m/s), ileri hiz sensoru varsa
  reverseFrac = 0.5, -- geri giderken hizin bu orani
  accel = 4,         -- hedef hiz en fazla bu hizla degisir (m/s^2)
  kFF = 12,          -- hedef hiz -> itici RPM on beslemesi (RPM / m/s)
  kpV = 25, kiV = 8, iVMax = 128,
  -- sag / sol (donus)
  sideMax = 160,     -- A/D tam basiliyken sag/sol iticinin hizi (RPM)
  steerSign = 1,     -- A/D ters calisiyorsa -1
  yawDamp = 3,       -- gimbal varsa: A/D birakilinca donmeyi durdurma gucu (RPM / derece/sn). 0 = kapali
  yawSign = 0,       -- gimbal donus yonu; ilk donuslerde kendisi ogrenir (0 = henuz bilinmiyor)
  flipSteer = true,  -- arac ters donmusken A/D'yi ters cevir (D yine saga dondursun)
  -- takla (Q)
  flipRPM = 256,     -- takla iticisinin hizi (RPM)
  flipTime = 1.5,    -- bir denemede takla iticisi en fazla bu kadar (sn) calisir
  flipPause = 0.7,   -- Q basili tutulurken basarisiz denemeden sonra bu kadar (sn) bekleyip tekrar dener
  flipReverse = true, -- tersten duze cevirirken takla iticisini ters calistir (havaya dogru donsun)
  flipCut = 0,       -- itici ne zaman dursun: 0 = arac yan yattiginda (90 derece). Takla fazla gelip arac
                     -- tam tur atiyorsa eksi yapin (-0.5 = 60 derecede durur), az geliyorsa arti (0.5 = 120)
}

-- ---------------------------------------------------------------- yardimcilar
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function round(v) return v >= 0 and math.floor(v + 0.5) or -math.floor(-v + 0.5) end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function sign(v) return v < 0 and -1 or 1 end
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
  cfg.thr = cfg.thr or {}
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
-- up: govdenin yukari ekseninin dunya yukarisiyla kosinusu (1 duz, -1 ters, 0 yan yatmis)
-- yawRate: gimbal'in acisal hizinin dikey bileseni (isareti cfg.yawSign ile duzeltilir)
local function attitude(g, w, F, R)
  local gl = math.sqrt(dot(g, g))
  if gl < 1e-6 then return 0, 0, 0, nil end
  local u = { -g[1] / gl, -g[2] / gl, -g[3] / gl }
  local pitch = math.deg(math.asin(clamp(dot(F, u), -1, 1)))
  local roll = math.deg(math.asin(clamp(-dot(R, u), -1, 1)))
  local yawRate
  if type(w) == "table" and type(w[1]) == "number" and type(w[3]) == "number" then yawRate = -dot(w, u) end
  return pitch, roll, u[2], yawRate
end

-- ---------------------------------------------------------------- kontrol
-- Takla (Q): basinca gimbal'den hangi tarafin ustte oldugu okunur, hedef tersi olur. Takla
-- iticisi arac yariyi (yan yatma) gecene kadar calisir. Q birakilmissa basarisiz deneme tekrarlanmaz
-- ve sonrasinda hicbir duzeltme yapilmaz. Q basili tutuldukca: basarisizsa kisa ara verip tekrar
-- dener, arac geri duserse yine dener.
local function flipControl(cfg, st, s, cmd, dt)
  local held = cmd.flip and true or false
  local press = held and not st.flipPrev
  st.flipPrev = held
  if st.flipBlock then -- acil durdurmadan sonra Q birakilana kadar bekle
    if held then return 0 end
    st.flipBlock = nil
  end
  if press and not st.flip then
    st.flip = { target = s.up and (s.up >= 0 and -1 or 1) or nil, phase = "fire", t = 0 }
    st.flipMsg = "Takla..."
  end
  local f = st.flip
  if not f then return 0 end
  f.t = f.t + dt
  local side = (f.target and s.up) and s.up * f.target or nil -- >0: hedef taraf ustte
  if f.phase == "fire" then
    if side and side > cfg.flipCut then
      -- yariyi gecti: itici durur
      if held then f.phase = "coast" else st.flip = nil end
      st.flipMsg = "Takla tamam"
      return 0
    end
    if f.t > cfg.flipTime then
      if held then f.phase, f.t = "pause", 0; st.flipMsg = "Takla olmadi, tekrar..."
      else st.flip = nil; st.flipMsg = f.target and "Takla olmadi" or "Takla (gimbal yok)" end
      return 0
    end
    -- hep havaya dogru dondur: takla itici govdeye gore hep ayni yone iter; arac tersken o yon
    -- yere bakar (arac yerden itildigi icin donemez). Tersken itici ters calistirilir.
    -- target -1 (duzden terse) -> ileri, +1 (tersten duze) -> geri
    local dir = (f.target == 1 and cfg.flipReverse) and -1 or 1
    return cfg.flipRPM * dir
  elseif f.phase == "pause" then
    if not held then st.flip = nil; st.flipMsg = "Takla olmadi"; return 0 end
    if f.t > cfg.flipPause then f.phase, f.t = "fire", 0 end
    return 0
  else -- coast: Q basili, takla oldu; geri duserse yine dene
    if not held then st.flip = nil; return 0 end
    if side and side < 0 then f.phase, f.t = "fire", 0; st.flipMsg = "Geri dustu, tekrar..." end
    return 0
  end
end

-- s: {yawRate, vf, up} (nil olabilir), cmd: {thr, turn, up, flip} (-1..1)
-- donus: out.lift / out.fwd / out.side / out.flip (RPM; fwd + ileri, side + saga)
local function control(cfg, st, s, cmd, dt)
  local out = { lift = 0, fwd = 0, side = 0 }
  out.flip = flipControl(cfg, st, s, cmd, dt) -- takla motor kapaliyken de calisir
  if not st.armed then
    st.lift, st.vSp, st.iV, st.yawAcc = 0, 0, 0, 0
    return out
  end
  st.lift = st.lift or 0
  if st.stopping then
    st.lift = st.lift - dt / math.max(cfg.spinDown, 0.1)
    if st.lift <= 0 then st.lift, st.armed, st.stopping = 0, false, false end
  else
    st.lift = math.min(1, st.lift + dt / math.max(cfg.spinUp, 0.1))
  end
  if cmd.up ~= 0 and not st.stopping then
    cfg.baseRPM = clamp(cfg.baseRPM + cmd.up * cfg.baseRate * dt, cfg.minBase, cfg.maxRPM)
  end
  out.lift = cfg.baseRPM * st.lift
  local driving = st.lift >= 1 and not st.stopping

  -- ileri / geri
  local thr = driving and clamp(cmd.thr, -1, 1) or 0
  if s.vf then
    local target = thr * cfg.maxSpeed * (thr < 0 and cfg.reverseFrac or 1)
    local step = cfg.accel * dt
    st.vSp = (st.vSp or 0) + clamp(target - (st.vSp or 0), -step, step)
    local err = st.vSp - s.vf
    if thr == 0 and math.abs(s.vf) < 0.3 then
      st.iV = (st.iV or 0) * 0.9
      out.fwd = 0
    else
      st.iV = clamp((st.iV or 0) + cfg.kiV * err * dt, -cfg.iVMax, cfg.iVMax)
      out.fwd = cfg.kFF * st.vSp + cfg.kpV * err + st.iV
    end
  else
    out.fwd = thr * cfg.fwdMax * (thr < 0 and cfg.reverseFrac or 1)
  end
  out.fwd = clamp(out.fwd, -cfg.fwdMax, cfg.fwdMax)

  -- sag / sol. Arac tersken sag/sol iticinin dunyadaki etkisi de ters doner (inv)
  local inv = (s.up and s.up < 0) and -1 or 1
  local turn = driving and clamp(cmd.turn * (cfg.steerSign or 1), -1, 1) or 0
  if math.abs(turn) > 0.05 then
    out.side = turn * cfg.sideMax * (cfg.flipSteer and inv or 1)
    -- gimbal'in donus yonunu ogren: tusla donerken olculen donus hangi isaretli?
    -- (takla sirasinda ogrenme: yan yatmisken olcum karisik)
    if s.yawRate and math.abs(s.up or 1) > 0.5 and not st.flip then
      st.yawAcc = (st.yawAcc or 0) + sign(out.side * inv) * s.yawRate * dt
      if math.abs(st.yawAcc) > 30 then
        local ys = sign(st.yawAcc)
        if cfg.yawSign ~= ys then cfg.yawSign = ys; st.learned = true end
        st.yawAcc = 0
      end
    end
  else
    st.yawAcc = 0
    -- birakinca donmeyi durdur (yon ogrenildiyse)
    if driving and s.yawRate and cfg.yawSign ~= 0 and cfg.yawDamp > 0 and math.abs(s.yawRate) > 1
      and math.abs(s.up or 1) > 0.5 and not st.flip then
      out.side = clamp(-cfg.yawDamp * s.yawRate * cfg.yawSign * inv, -cfg.sideMax, cfg.sideMax)
    end
  end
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

  -- gimbal (istege bagli)
  local gims = {}
  for _, n in ipairs(namesOfType("gimbal_sensor")) do gims[#gims + 1] = { name = n } end
  for _, id in ipairs(podIds) do if pods[id].gimbal then gims[#gims + 1] = { name = "gimbal", pod = id } end end
  cfg.gimbal = nil
  if #gims == 1 then cfg.gimbal = gims[1]
  elseif #gims > 1 then
    print("Birden cok gimbal var, hangisi?")
    for i, g in ipairs(gims) do print("  " .. i .. ") " .. refLabel(g)) end
    local gi
    repeat gi = tonumber(ask("Gimbal", 1)) until gi and gims[gi]
    cfg.gimbal = gims[gi]
  end
  print("Gimbal : " .. (cfg.gimbal and refLabel(cfg.gimbal) or "YOK (A/D birakinca donme durmaz)"))

  print("")
  print("Araci monte ettiginiz (assemble) anda ON tarafi")
  print("hangi yone bakiyordu? (F3 ekraninda Facing)")
  cfg.front = askChoice("On yonu", { "north", "south", "east", "west" }, cfg.front or "north")
  cfg.podFront = {}
  local function frontOf(pod)
    if not pod then return cfg.front end
    if not cfg.podFront[pod] then
      cfg.podFront[pod] = askChoice("Pod #" .. pod .. " seviyesinin ON yonu", { "north", "south", "east", "west" }, cfg.front)
    end
    return cfg.podFront[pod]
  end
  if cfg.gimbal then cfg.gimbal.front = frontOf(cfg.gimbal.pod) end

  cfg.velF = nil
  local idx = { x = 1, y = 2, z = 3 }
  local vs = {}
  for _, n in ipairs(namesOfType("velocity_sensor")) do
    vs[#vs + 1] = { name = n, axis = tostring(peripheral.call(n, "getAxis")):lower() }
  end
  for _, id in ipairs(podIds) do
    for _, v in ipairs(pods[id].vel or {}) do vs[#vs + 1] = { name = v.name, axis = v.axis, pod = id } end
  end
  for _, v in ipairs(vs) do
    local F = vectors(frontOf(v.pod))
    local i = idx[v.axis]
    if i and F[i] ~= 0 and not cfg.velF then cfg.velF = { name = v.name, pod = v.pod, sign = F[i] } end
  end
  print("Ileri hiz sensoru: " .. (cfg.velF and refLabel(cfg.velF) or "YOK (W/S iticiyi dogrudan surer)"))

  print("")
  print("Arac YERDE olmali. Her kontrolcu cevap verene")
  print("kadar 48 RPM ile 3 sn donup 1.5 sn duracak.")
  print("Enter...")
  read()
  local function set(ref, v)
    if ref.pod then rednet.send(ref.pod, { t = "spd", v = { [ref.name] = v } }, POD_PROTO)
    else pcall(setRPM, ref.name, v) end
  end
  cfg.thr = {}
  for i, ref in ipairs(cands) do
    local function pulse()
      while true do
        for _ = 1, 3 do set(ref, 48); sleep(1) end -- pod'a saniyede bir tekrar (yoksa yavaslar)
        set(ref, 0); sleep(1.5)
      end
    end
    print("")
    print(("Kontrolcu %d/%d (%s)"):format(i, #cands, refLabel(ref)))
    print("  1=YUKARI itici  2=ILERI/GERI itici")
    print("  3=SAG/SOL itici  4=TAKLA itici  0=hicbiri")
    local n
    repeat n = tonumber(ask("Hangi itici calisti?", nil, pulse)) until n and n >= 0 and n <= 4
    set(ref, 0)
    if n >= 1 then
      local k = ORDER[n]
      local sg = askYes(THRUSTERS[k].q, true, pulse) and 1 or -1
      cfg.thr[k] = { motor = ref.name, pod = ref.pod, sign = sg }
      print("  -> " .. THRUSTERS[k].label .. " tamam")
    end
    set(ref, 0)
  end

  print("")
  local ids = ask("Tablet ID'leri (virgulle, bos=herkes)", "")
  cfg.pilots = {}
  for id in ids:gmatch("%d+") do cfg.pilots[#cfg.pilots + 1] = tonumber(id) end
  cfg.name = ask("Arac adi", cfg.name or ("hover" .. os.getComputerID()))
  cfg.yawSign = 0 -- yeni kurulum: donus yonu yeniden ogrenilsin
  cfg.corners, cfg.rear = nil, nil -- eski (5 iticili) kurulum

  local ok = true
  for _, k in ipairs(REQUIRED) do
    if not cfg.thr[k] then ok = false; print("EKSIK: " .. THRUSTERS[k].label) end
  end
  if not cfg.thr.flip then print("Takla itici yok (Q calismaz)") end
  saveTable(CFG_PATH, cfg)
  saveTable(STATE_PATH, { armed = false })
  print(ok and "Kurulum kaydedildi. 'hover' ile baslatin." or "Kaydedildi ama eksik itici var; calismaz.")
end

-- ---------------------------------------------------------------- surus
local function drive()
  local cfg = loadCfg()
  for _, k in ipairs(REQUIRED) do
    if not cfg.thr[k] then error("Kurulum eksik/eski: " .. THRUSTERS[k].label .. ". 'hover setup'", 0) end
  end
  openModem()
  local F, R = vectors(cfg.gimbal and cfg.gimbal.front or cfg.front)
  local function wrapLocal(ref) return ref and not ref.pod and peripheral.wrap(ref.name) or nil end
  local gimbal, velF = wrapLocal(cfg.gimbal), wrapLocal(cfg.velF)
  -- kullanilan pod'lar ve onlardan gelen son sensor verisi
  local podUsed, podSens = {}, {}
  local function usePod(ref) if ref and ref.pod then podUsed[ref.pod] = true end end
  usePod(cfg.gimbal); usePod(cfg.velF)
  for _, k in ipairs(ORDER) do if cfg.thr[k] then usePod(cfg.thr[k]) end end
  if next(podUsed) and not rednet.isOpen() then error("Pod'lar icin ender modem gerekli.", 0) end
  local function podFresh(id) return podSens[id] and now() - podSens[id].at < 0.6 end

  local st = { armed = false }
  local saved = loadTable(STATE_PATH)
  local msg = ""
  if saved and saved.armed then
    st.armed, st.lift = true, 1 -- yeniden baslatma: calisir halde devam
    msg = "Yeniden baslatildi"
  end
  local function saveState() saveTable(STATE_PATH, { armed = st.armed and not st.stopping }) end

  -- motor yazma: yerelde sadece degisince (ve saniyede bir yenile); pod'lara her karede toplu
  local sent, sentAt = {}, {}
  local function writer(name, rpm, t)
    rpm = round(rpm)
    if sent[name] == rpm and t - (sentAt[name] or 0) < 1 then return nil end
    sent[name], sentAt[name] = rpm, t
    return function() pcall(setRPM, name, rpm) end
  end
  local function stopAll()
    local batch = {}
    for _, k in ipairs(ORDER) do
      local c = cfg.thr[k]
      if c and c.pod then batch[c.pod] = batch[c.pod] or {}; batch[c.pod][c.motor] = 0
      elseif c then pcall(setRPM, c.motor, 0) end
    end
    for id, v in pairs(batch) do rednet.send(id, { t = "spd", v = v }, POD_PROTO) end
  end

  local s, out = {}, { lift = 0, fwd = 0, side = 0 }
  local function frameIO(t)
    local jobs, r = {}, {}
    if gimbal then
      jobs[#jobs + 1] = function()
        local ok, g = pcall(gimbal.getGravity)
        if ok and type(g) == "table" and type(g[1]) == "number" then r.g = g end
      end
      jobs[#jobs + 1] = function()
        local ok, w = pcall(gimbal.getAngularRates)
        if ok and type(w) == "table" then r.w = w end
      end
    end
    if velF then jobs[#jobs + 1] = function()
      local ok, v = pcall(velF.getVelocity); if ok and type(v) == "number" then r.vf = v end
    end end
    local batch = {}
    for _, k in ipairs(ORDER) do
      local c = cfg.thr[k] or { skip = true }
      local rpm = (out[k] or 0) * (c.sign or 1)
      if c.skip then -- takla itici yok
      elseif c.pod then batch[c.pod] = batch[c.pod] or {}; batch[c.pod][c.motor] = round(rpm)
      else
        local j = writer(c.motor, rpm, t)
        if j then jobs[#jobs + 1] = j end
      end
    end
    for id, v in pairs(batch) do rednet.send(id, { t = "spd", v = v }, POD_PROTO) end
    if #jobs > 0 then parallel.waitForAll(table.unpack(jobs)) end
    -- pod'daki sensorler: son gelen veri (taze ise)
    if cfg.gimbal and cfg.gimbal.pod and podFresh(cfg.gimbal.pod) then
      local p = podSens[cfg.gimbal.pod]
      if type(p.g) == "table" and type(p.g[1]) == "number" then r.g = p.g end
      if type(p.w) == "table" then r.w = p.w end
    end
    if cfg.velF and cfg.velF.pod and podFresh(cfg.velF.pod) then
      local v = type(podSens[cfg.velF.pod].vel) == "table" and podSens[cfg.velF.pod].vel[cfg.velF.name]
      if type(v) == "number" then r.vf = v end
    end
    s.vf = r.vf and r.vf * cfg.velF.sign or nil
    if r.g then
      s.pitch, s.roll, s.up, s.yawRate = attitude(r.g, r.w, F, R)
    else
      s.pitch, s.roll, s.up, s.yawRate = nil, nil, nil, nil
    end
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
    [keys.q] = { "flip", 1 },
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
        st.flip, st.flipBlock = nil, true
        msg = "ACIL DURDURMA"
        saveState()
      else
        msg = "Acil durdurma icin tekrar K"
      end
      killAt = t
    end
  end
  local function command()
    local c = { thr = 0, turn = 0, up = 0, flip = 0 }
    for k in pairs(held) do local m = KEYMAP[k]; c[m[1]] = c[m[1]] + m[2] end
    if remote and now() - remoteAt < 1 then
      if (tonumber(remote.flip) or 0) > 0 then c.flip = 1 end
      c.thr = c.thr + (tonumber(remote.thr) or 0)
      c.turn = c.turn + (tonumber(remote.turn) or 0)
      c.up = c.up + (tonumber(remote.up) or 0)
    end
    c.thr, c.turn, c.up = clamp(c.thr, -1, 1), clamp(c.turn, -1, 1), clamp(c.up, -1, 1)
    c.flip = (c.flip > 0) and cfg.thr.flip ~= nil
    return c
  end

  local function draw()
    term.setBackgroundColor(colors.black); term.clear(); term.setCursorPos(1, 1)
    print("Hover: " .. tostring(cfg.name))
    print((st.armed and (st.stopping and "DURUYOR" or "CALISIYOR") or "KAPALI") ..
      string.format("  yukseklik %d RPM", round(cfg.baseRPM)))
    print(string.format("Itici yukari %d  ileri %+d  yan %+d", round(out.lift), round(out.fwd), round(out.side)))
    if s.up then print("Durus: " .. (s.up >= 0.5 and "DUZ" or (s.up <= -0.5 and "TERS" or "YAN")) ..
      (st.flip and "  (takla)" or "") .. (st.flipMsg and ("  " .. st.flipMsg) or "")) end
    print("Hiz: " .. (s.vf and string.format("%+.1f m/s", s.vf) or "-"))
    if s.pitch then
      print(string.format("Burun %+.0f Yatis %+.0f Donus %+.0f", s.pitch, s.roll, (s.yawRate or 0) * (cfg.yawSign ~= 0 and cfg.yawSign or 1)))
      print("Donus durdurma: " .. (cfg.yawDamp <= 0 and "kapali" or (cfg.yawSign == 0 and "ogreniyor (A/D ile donun)" or "acik")))
    elseif cfg.gimbal then print("Gimbal okunamiyor") end
    print("")
    print("W/S ileri-geri  A/D sol-sag")
    print("Space/Shift yukari-asagi")
    print("T calistir/durdur  K K acil")
    if cfg.thr.flip then print("Q takla (basili tut: denemeye devam)") end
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
      if st.learned then st.learned = false; saveTable(CFG_PATH, cfg); msg = "Donus yonu ogrenildi" end
      if wasArmed and not st.armed then saveTable(CFG_PATH, cfg); saveState() end
      if t - lastTel > 0.2 then
        lastTel = t
        local tel = { t = "tel", name = cfg.name, armed = st.armed, stopping = st.stopping, base = cfg.baseRPM,
          pitch = s.pitch, roll = s.roll, ok = s.pitch ~= nil, vf = s.vf, lift = out.lift, fwd = out.fwd,
          side = out.side, up = s.up, flipping = st.flip ~= nil, flipMsg = st.flipMsg, hasFlip = cfg.thr.flip ~= nil,
          msg = s.podLost and ("Pod #" .. s.podLost .. " baglanti yok") or msg, thr = cmd.thr }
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
        podSens[a] = { g = b.g, w = b.w, vel = b.vel, at = now() }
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
    -- beklenmeyen hata: yerel iticileri durdurmaya calis (pod'lar komut gelmeyince kendiliginden yavaslar)
    local cfg = loadTable(CFG_PATH) or {}
    for _, c in pairs(cfg.thr or {}) do if not c.pod then pcall(setRPM, c.motor, 0) end end
    error(err, 0)
  end
else
  print("Kullanim: hover | hover setup | hover ayar [ad deger]")
end
