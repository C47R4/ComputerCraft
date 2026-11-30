-- Arac donanim katmani.
--
-- Arac yapilandirmasindaki "controls" tablosu soyut kanallari (thrust, yaw, lift, strafe, drill, ...)
-- gercek donanima baglar. Her kanal -1..1 (ya da acik/kapali icin 0/1) deger alir.
--
-- Kanal tipleri:
--   { type = "rs", side = "back", neg = "front", analog = true, relay = "redstone_relay_0" }
--       Pozitif deger -> side, negatif deger -> neg yuzune redstone. analog=false ise acik/kapali.
--       relay verilirse bilgisayarin kendi yuzleri yerine o redstone relay kullanilir.
--   { type = "bundled", side = "back", color = colors.red, neg = colors.blue }
--   { type = "rsc", peripheral = "Create_RotationSpeedController_0", max = 128 }
--       Create Rotation Speed Controller: setTargetSpeed(deger * max)
--   { type = "call", peripheral = "x", method = "setThrottle", center = 0, range = 1, args = {..}, round = false }
--       Herhangi bir peripheral metodu: method(args..., center + deger * range)
--       (Create: Avionics gibi eklentilerin setter metodlari icin; isimleri tools/probe.lua ile bulun)
--   { type = "multi", list = { kanal1, kanal2, ... } }   ayni degeri birden fazla cikisa yazar
-- Her kanalda: invert = true (isareti cevirir), deadband = 0.05, scale = 1
--
-- "pose" tablosu konum ve yon kaynagini secer:
--   position = { type = "gps" }                                  (varsayilan)
--   position = { type = "call", peripheral = "x", method = "getPosition" }  -> {x,y,z} ya da x,y,z
--   heading  = { type = "motion" }                               (varsayilan: hareket yonunden tahmin)
--   heading  = { type = "call", peripheral = "x", method = "getYaw", offset = 0, sign = 1 }
--   heading  = { type = "quat", peripheral = "x", method = "getOrientation", forward = {x=0,y=0,z=-1} }
--   heading  = { type = "gps2", beacon = 12, offset = 0 }
--       Burunda tools/beacon.lua calistiran 2. bilgisayar (id 12) -> yon = kic->burun vektoru.
--       Ek mod gerektirmez; sadece GPS ile hassas yon icin onerilen yontem.
--   Aci kurali: 0 = dogu(+x), 90 = guney(+z), 180 = bati, 270 = kuzey.
local U = require("lib.util")

local D = {}
D.__index = D

local function wrapOrErr(name)
  local p = peripheral.wrap(name)
  if not p then error("Peripheral yok: " .. tostring(name), 0) end
  return p
end

local function makeWriter(ch)
  local t = ch.type
  if t == "rs" then
    local dev = ch.relay and wrapOrErr(ch.relay) or redstone
    local function put(side, v)
      if not side then return end
      if ch.analog == false then dev.setOutput(side, v > 0)
      else dev.setAnalogOutput(side, math.floor(U.clamp(v, 0, 1) * 15 + 0.5)) end
    end
    return function(v)
      if ch.neg then
        put(ch.side, v > 0 and v or 0); put(ch.neg, v < 0 and -v or 0)
      else
        put(ch.side, math.abs(v))
      end
    end
  elseif t == "bundled" then
    local dev = ch.relay and wrapOrErr(ch.relay) or redstone
    return function(v)
      local cur = dev.getBundledOutput(ch.side)
      local on, off = 0, 0
      if v > 0.5 then on = ch.color; off = ch.neg or 0
      elseif v < -0.5 and ch.neg then on = ch.neg; off = ch.color
      else off = ch.color + (ch.neg or 0) end
      cur = colors.combine(colors.subtract(cur, off), on)
      dev.setBundledOutput(ch.side, cur)
    end
  elseif t == "rsc" then
    local p = wrapOrErr(ch.peripheral)
    local max = ch.max or 128
    return function(v) p.setTargetSpeed(math.floor(v * max + 0.5)) end
  elseif t == "call" then
    local p = wrapOrErr(ch.peripheral)
    local fn = p[ch.method]
    if type(fn) ~= "function" then error(ch.peripheral .. " uzerinde metod yok: " .. tostring(ch.method), 0) end
    local args = ch.args or {}
    return function(v)
      local out = (ch.center or 0) + v * (ch.range or 1)
      if ch.round then out = math.floor(out + 0.5) end
      local a = {}
      for i = 1, #args do a[i] = args[i] end
      a[#a + 1] = out
      fn(table.unpack(a))
    end
  elseif t == "multi" then
    local ws = {}
    for i, sub in ipairs(ch.list or {}) do
      local w = makeWriter(sub)
      ws[i] = function(v)
        if sub.invert then v = -v end
        w(v * (sub.scale or 1))
      end
    end
    return function(v) for _, w in ipairs(ws) do w(v) end end
  end
  error("Bilinmeyen kanal tipi: " .. tostring(t), 0)
end

function D.new(vcfg)
  local self = setmetatable({ channels = {}, values = {}, pose = vcfg.pose or {} }, D)
  for name, ch in pairs(vcfg.controls or {}) do
    local w = makeWriter(ch)
    self.channels[name] = { cfg = ch, write = w }
  end
  -- konum/yon okuyucular
  local pos = self.pose.position or { type = "gps" }
  if pos.type == "call" then
    local p = wrapOrErr(pos.peripheral)
    self.readPos = function()
      local a, b, c = p[pos.method]()
      if type(a) == "table" then return a.x or a[1], a.y or a[2], a.z or a[3] end
      return a, b, c
    end
  else
    self.readPos = function() return gps.locate(pos.timeout or 0.5) end
  end
  local hd = self.pose.heading or { type = "motion" }
  if hd.type == "call" then
    local p = wrapOrErr(hd.peripheral)
    self.readHeading = function()
      local y = p[hd.method]()
      if type(y) ~= "number" then return nil end
      return ((hd.sign or 1) * y + (hd.offset or 0)) % 360
    end
  elseif hd.type == "gps2" then
    self.beaconId = hd.beacon
    self.readHeading = function(pos, vel)
      local b = self.beacon
      if not b or not pos then return nil end
      local age = U.now() - b.t
      if age > 2 then return nil end
      -- isaretci konumu biraz eski: aracin hiziyla ileri tasi
      local bx = b.x + (vel and vel.x or 0) * age
      local bz = b.z + (vel and vel.z or 0) * age
      local dx, dz = bx - pos.x, bz - pos.z
      if dx * dx + dz * dz < 1 then return nil end
      return (U.heading(dx, dz) + (hd.offset or 0)) % 360
    end
  elseif hd.type == "quat" then
    local p = wrapOrErr(hd.peripheral)
    local f = hd.forward or { x = 0, y = 0, z = -1 }
    self.readHeading = function()
      local a, b, c, d = p[hd.method]()
      local q
      if type(a) == "table" then q = { x = a.x or a[1], y = a.y or a[2], z = a.z or a[3], w = a.w or a[4] }
      else q = { x = a, y = b, z = c, w = d } end
      if not (q.x and q.y and q.z and q.w) then return nil end
      -- v' = v + 2w(q x v) + 2 q x (q x v)
      local tx = 2 * (q.y * f.z - q.z * f.y)
      local ty = 2 * (q.z * f.x - q.x * f.z)
      local tz = 2 * (q.x * f.y - q.y * f.x)
      local vx = f.x + q.w * tx + (q.y * tz - q.z * ty)
      local vz = f.z + q.w * tz + (q.x * ty - q.y * tx)
      if math.abs(vx) + math.abs(vz) < 1e-6 then return nil end
      return (U.heading(vx, vz) + (hd.offset or 0)) % 360
    end
  end
  self:stopAll()
  return self
end

function D:has(name) return self.channels[name] ~= nil end

-- Kanala deger yaz (degismediyse donanima tekrar yazmaz)
function D:set(name, v)
  local ch = self.channels[name]
  if not ch then return false end
  v = tonumber(v) or 0
  local c = ch.cfg
  if c.invert then v = -v end
  v = U.clamp(v * (c.scale or 1), -1, 1)
  if math.abs(v) < (c.deadband or 0) then v = 0 end
  v = U.round(v, 3)
  if self.values[name] == v then return true end
  self.values[name] = v
  local ok, err = pcall(ch.write, v)
  if not ok then self.lastError = name .. ": " .. tostring(err) end
  return ok
end

function D:get(name) return self.values[name] or 0 end

local MOTION = { thrust = true, yaw = true, lift = true, strafe = true }

-- Sadece hareket kanallarini sifirla (aletler acik kalir)
function D:stopMotion(hoverLift)
  for n in pairs(MOTION) do self:set(n, n == "lift" and (hoverLift or 0) or 0) end
end

function D:stopAll(hoverLift)
  for n in pairs(self.channels) do self:set(n, n == "lift" and (hoverLift or 0) or 0) end
end

function D:channelNames()
  local r = {}
  for n in pairs(self.channels) do r[#r + 1] = n end
  table.sort(r)
  return r
end

return D
