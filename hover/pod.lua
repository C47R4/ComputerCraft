-- Hover Motoru pod'u
-- Ana bilgisayarin goremedigi bir alt seviyede (sublevel; ornek: iple bagli itici platformu)
-- duran hiz kontrolculerini surer, o seviyedeki gimbal / hiz sensorlerini okuyup gonderir.
-- Bu bilgisayar o seviyeye konur: kontrolculere degsin ya da o seviyedeki avionics
-- controller'a duz kabloyla (bilgisayarda wired modem) bagli olsun. Uzerinde ender modem olur.
-- Bir pod birden cok kontrolcu surebilir (4 kosenin hepsi ayni seviyedeyse tek pod yeter).
--
-- Kullanim: pod          -> calistir (acilista otomatik)
--           pod reset    -> baska araca baglanmak icin eslesmeyi sil
--
-- Baglanti kesilirse: 1 sn son hizda kalir, sonra yavasca (20 RPM/sn) yavaslar (arac suzulerek iner).

local POD_PROTO = "hover_motor_pod"
local CFG = "/hover_pod.cfg"

local MOTOR_TYPES = {
  { type = "Create_RotationSpeedController", fn = "setTargetSpeed" },
  { type = "Create_CreativeMotor", fn = "setGeneratedSpeed" },
}
local motors, motorList = {}, {}
for _, n in ipairs(peripheral.getNames()) do
  for _, m in ipairs(MOTOR_TYPES) do
    if peripheral.hasType(n, m.type) then
      motors[n] = peripheral.wrap(n)[m.fn]
      motorList[#motorList + 1] = n
      break
    end
  end
end
table.sort(motorList)
local gimbal = peripheral.find("gimbal_sensor")
local vels = {}
for _, n in ipairs(peripheral.getNames()) do
  if peripheral.hasType(n, "velocity_sensor") then
    local ok, axis = pcall(peripheral.call, n, "getAxis")
    vels[#vels + 1] = { name = n, axis = ok and tostring(axis):lower() or "?", get = peripheral.wrap(n).getVelocity }
  end
end
if #motorList == 0 and not gimbal and #vels == 0 then
  error("Bu bilgisayara bagli hiz kontrolcusu / sensor yok (kontrolcuye degmeli ya da kabloyla bagli olmali).", 0)
end
local modem = peripheral.find("modem", function(_, m) return m.isWireless() end)
if not modem then error("Ender/kablosuz modem gerekli.", 0) end
rednet.open(peripheral.getName(modem))

local cfg = {}
if fs.exists(CFG) then
  local f = fs.open(CFG, "r"); cfg = textutils.unserialize(f.readAll()) or {}; f.close()
end
local function save()
  pcall(function() local f = fs.open(CFG, "w"); f.write(textutils.serialize(cfg)); f.close() end)
end
if ({ ... })[1] == "reset" then cfg = {}; save(); print("Pod eslesmesi silindi.") end

local function now() return os.epoch("utc") / 1000 end
local target, applied, lastMsg = {}, {}, -100
for _, n in ipairs(motorList) do target[n] = 0 end

local function draw()
  term.clear(); term.setCursorPos(1, 1)
  print("Hover pod #" .. os.getComputerID())
  print("Arac : " .. (cfg.master and ("#" .. cfg.master) or "eslesmedi"))
  print("Gimbal: " .. (gimbal and "var" or "yok") .. "  hiz sensoru: " .. #vels)
  for _, n in ipairs(motorList) do print(("%s: %d RPM"):format(n, applied[n] or 0)) end
  if cfg.master and now() - lastMsg > 1 then print("Baglanti yok!") end
end

local function fromMaster(id) return cfg.master == nil or cfg.master == id end

local function receiver()
  while true do
    local id, msg = rednet.receive(POD_PROTO)
    if type(msg) == "table" then
      if msg.t == "ping" then
        local vl = {}
        for _, v in ipairs(vels) do vl[#vl + 1] = { name = v.name, axis = v.axis } end
        rednet.send(id, { t = "pong", master = cfg.master, motors = motorList, gimbal = gimbal ~= nil, vel = vl }, POD_PROTO)
      elseif msg.t == "bind" and fromMaster(id) then
        cfg.master = id; save()
        for n in pairs(target) do target[n] = 0 end
        lastMsg = now()
      elseif msg.t == "spd" and fromMaster(id) and type(msg.v) == "table" then
        for n, v in pairs(msg.v) do
          if target[n] ~= nil and type(v) == "number" then
            target[n] = math.max(-256, math.min(256, math.floor(v + 0.5)))
          end
        end
        lastMsg = now()
        os.queueEvent("pod_kick")
      end
    end
  end
end

local function worker()
  local drawAt, decayAt, sentAt = 0, now(), 0
  while true do
    local t = now()
    -- baglanti yok: yavasca dur
    if t - lastMsg > 1 then
      local d = 20 * (t - decayAt)
      for n, v in pairs(target) do
        if v > 0 then target[n] = math.max(0, v - d) elseif v < 0 then target[n] = math.min(0, v + d) end
      end
    end
    decayAt = t
    local jobs, r = {}, { vel = {} }
    for n, v in pairs(target) do
      local rv = math.floor(v + 0.5)
      if rv ~= applied[n] then
        jobs[#jobs + 1] = function() if pcall(motors[n], rv) then applied[n] = rv end end
      end
    end
    local sensing = cfg.master and (gimbal or #vels > 0)
    if sensing then
      if gimbal then
        jobs[#jobs + 1] = function()
          local ok, g = pcall(gimbal.getGravity)
          if ok and type(g) == "table" then r.g = g end
        end
        jobs[#jobs + 1] = function()
          local ok, w = pcall(gimbal.getAngularRates)
          if ok and type(w) == "table" then r.w = w end
        end
      end
      for _, v in ipairs(vels) do jobs[#jobs + 1] = function()
        local ok, x = pcall(v.get)
        if ok and type(x) == "number" then r.vel[v.name] = x end
      end end
    end
    if #jobs > 0 then parallel.waitForAll(table.unpack(jobs)) end
    -- sensor verisi her turda, sensor yoksa 0.25 sn'de bir "buradayim"
    if cfg.master and (sensing or t - sentAt > 0.25) then
      sentAt = t
      rednet.send(cfg.master, { t = "sens", g = r.g, w = r.w, vel = r.vel }, POD_PROTO)
    end
    -- her turda mutlaka bekle: bazi sensor/kontrolcu cagrilari hic beklemeden doner ve
    -- dongu hic durmazsa CC programi "Too long without yielding" ile kapatir
    do
      local tm = os.startTimer(0.05)
      while true do
        local e, p = os.pullEvent()
        if e == "pod_kick" or (e == "timer" and p == tm) then break end
      end
    end
    if t - drawAt > 0.5 then drawAt = t; draw() end
  end
end

draw()
parallel.waitForAny(receiver, worker)
