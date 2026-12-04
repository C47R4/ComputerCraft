-- Kargo Drone pervane pod'u
-- Swivel bearing'in uzerindeki (egilen) alt-gemide duran "hiz" motorunu surer.
-- Bu bilgisayar o motora degecek sekilde (veya kabloyla) ayni alt-gemiye konur,
-- uzerinde ender modem olur. Ucus bilgisayari hiz komutunu buraya gonderir.
--
-- Baglanti kesilirse: 2 sn son hizda kalir, sonra yavasca (10 RPM/sn) yavaslar.

local POD_PROTO = "kargo_drone_pod"
local CFG = "/pod.cfg"

-- creative motor, ya da New Age elektrik motoru + Rotation Speed Controller
local motor
local c = peripheral.find("Create_CreativeMotor")
if c then motor = { set = c.setGeneratedSpeed } end
if not motor then
  local sc = peripheral.find("Create_RotationSpeedController")
  if sc then motor = { set = sc.setTargetSpeed } end
end
if not motor then error("Bu bilgisayara bagli creative motor veya rotation speed controller yok.", 0) end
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

local args = { ... }
if args[1] == "reset" then cfg = {}; save(); print("Pod eslesmesi silindi.") end

local function now() return os.epoch("utc") / 1000 end
local target, applied, lastMsg = 0, nil, now()

local function draw()
  term.clear(); term.setCursorPos(1, 1)
  print("Kargo Drone pod #" .. os.getComputerID())
  print("Drone : " .. (cfg.master and ("#" .. cfg.master) or "eslesmedi"))
  print("Kose  : " .. (cfg.corner or "-"))
  print("Hiz   : " .. tostring(applied or 0) .. " RPM")
  if now() - lastMsg > 2 then print("Baglanti yok!") end
end

local function receiver()
  while true do
    local id, msg = rednet.receive(POD_PROTO)
    if type(msg) == "table" then
      if msg.t == "ping" then
        rednet.send(id, { t = "pong", master = cfg.master, corner = cfg.corner }, POD_PROTO)
      elseif msg.t == "bind" and (cfg.master == nil or cfg.master == id) then
        cfg.master, cfg.corner = id, msg.corner
        save()
      elseif msg.t == "spd" and (cfg.master == nil or cfg.master == id) and type(msg.v) == "number" then
        target = math.max(-256, math.min(256, math.floor(msg.v + 0.5)))
        lastMsg = now()
        os.queueEvent("pod_kick")
      end
    end
  end
end

local function applier()
  local drawAt, decayAt = 0, 0
  while true do
    if now() - lastMsg > 2 and target ~= 0 and now() - decayAt >= 0.1 then
      decayAt = now()
      target = target - (target > 0 and 1 or -1) -- yavas inis: 10 RPM/sn
    end
    if target ~= applied then
      local t = target
      -- motor bir an ulasilamazsa pod cokmesin; bir sonraki turda tekrar dener
      if pcall(motor.set, t) then applied = t else sleep(0.1) end
    else
      local tm = os.startTimer(0.1)
      while true do
        local e, p = os.pullEvent()
        if e == "pod_kick" or (e == "timer" and p == tm) then break end
      end
    end
    if now() - drawAt > 0.5 then drawAt = now(); draw() end
  end
end

parallel.waitForAny(receiver, applier)
