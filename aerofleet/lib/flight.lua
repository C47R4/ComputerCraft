-- Ucus kontrolcusu.
-- Konum/yon okur, hizi tahmin eder ve hedef noktaya gitmek icin thrust/yaw/lift/strafe kanallarini surer.
--
-- Kanal kurallari (gerekirse aracin kanalinda invert = true yapin):
--   thrust +1 = ileri,  yaw +1 = saga don (dogu -> guney),  lift +1 = yuksel,  strafe +1 = saga kay
-- "calib" komutu her kanali kisa sure calistirip olculen hareketi gosterir.
local U = require("lib.util")

local F = {}
F.__index = F

function F.new(driver, fcfg, tick)
  local self = setmetatable({
    drv = driver, c = fcfg, tick = tick or 0.2,
    pos = nil, vel = { x = 0, y = 0, z = 0 }, heading = nil, yawRate = 0,
    liftI = 0, lastT = nil,
  }, F)
  self.holonomic = fcfg.holonomic or (driver:has("strafe") and fcfg.holonomic ~= false)
  return self
end

-- Konum/yon guncelle. false donerse konum okunamadi.
function F:update()
  local x, y, z = self.drv.readPos()
  local t = U.now()
  if not x then self.posFail = (self.posFail or 0) + 1; return false end
  self.posFail = 0
  local p = { x = x, y = y, z = z }
  if self.pos and self.lastT and t > self.lastT then
    local dt = t - self.lastT
    local a = 0.5 -- alcak geciren filtre
    self.vel.x = self.vel.x * (1 - a) + (p.x - self.pos.x) / dt * a
    self.vel.y = self.vel.y * (1 - a) + (p.y - self.pos.y) / dt * a
    self.vel.z = self.vel.z * (1 - a) + (p.z - self.pos.z) / dt * a
  end
  local prevH, h = self.heading, nil
  if self.drv.readHeading then
    local ok, v = pcall(self.drv.readHeading, p, self.vel)
    if ok then h = v end
  end
  if h == nil then
    local hs = math.sqrt(self.vel.x ^ 2 + self.vel.z ^ 2)
    if hs > 0.5 and (self.drv:get("thrust") >= 0) then h = U.heading(self.vel.x, self.vel.z)
    elseif hs > 0.5 then h = (U.heading(self.vel.x, self.vel.z) + 180) % 360
    else h = prevH end
  end
  if h and prevH and self.lastT and t > self.lastT then
    local r = U.angleDiff(h, prevH) / (t - self.lastT)
    self.yawRate = self.yawRate * 0.5 + r * 0.5
  end
  self.heading, self.pos, self.lastT = h, p, t
  return true
end

function F:hspeed() return math.sqrt(self.vel.x ^ 2 + self.vel.z ^ 2) end
function F:speed() return math.sqrt(self.vel.x ^ 2 + self.vel.y ^ 2 + self.vel.z ^ 2) end

function F:idle() self.liftI = 0; self.drv:stopMotion(self.c.hoverLift) end

-- Tek kontrol adimi. target: {x,y,z}; opts.heading: varista istenen yon; opts.maxSpeed
-- Doner: hedefe yatay uzaklik, dikey fark
function F:step(target, opts)
  opts = opts or {}
  local c, d = self.c, self.drv
  if not self.pos then d:stopMotion(c.hoverLift); return math.huge, math.huge end
  local p = self.pos
  local dx, dz, dy = target.x - p.x, target.z - p.z, target.y - p.y
  local dist = math.sqrt(dx * dx + dz * dz)

  -- dikey: istenen dikey hiz -> lift
  local vyDes = U.clamp(dy * 0.8, -(opts.maxClimb or c.maxClimb), opts.maxClimb or c.maxClimb)
  local ey = vyDes - self.vel.y
  self.liftI = U.clamp(self.liftI + ey * (c.kLiftI or 0.02) * self.tick, -0.5, 0.5)
  d:set("lift", c.hoverLift + c.kLift * ey + self.liftI)

  -- yatay: istenen hiz vektoru
  local maxS = opts.maxSpeed or c.maxSpeed
  local sDes = 0
  if dist > (c.arriveDist * 0.5) then
    sDes = math.max(0.5, math.min(maxS, maxS * dist / c.slowDist))
  end
  local vdx, vdz = 0, 0
  if dist > 1e-3 then vdx, vdz = dx / dist * sDes, dz / dist * sDes end

  local h = self.heading
  if h == nil then
    -- yon bilinmiyor: yonu ogrenmek icin hafifce ileri it
    d:set("thrust", 0.3); d:set("yaw", 0); d:set("strafe", 0)
    return dist, dy
  end
  local hr = math.rad(h)
  local fx, fz = math.cos(hr), math.sin(hr)      -- ileri birim vektor
  local rx, rz = -fz, fx                          -- sag birim vektor (saat yonu)
  local vF = self.vel.x * fx + self.vel.z * fz
  local vR = self.vel.x * rx + self.vel.z * rz

  local wantH
  if self.holonomic then
    wantH = opts.heading or self.holdHeading or h
    local dF = vdx * fx + vdz * fz
    local dR = vdx * rx + vdz * rz
    d:set("thrust", c.kThrust * (dF - vF))
    d:set("strafe", c.kStrafe * (dR - vR))
  else
    local close = c.closeDist or 6
    if dist > close then
      wantH = U.heading(dx, dz)
      local err = U.angleDiff(wantH, h)
      local along = 0
      if self.drv.readHeading then
        -- yon sensoru var: once yerinde don, hizalaninca ilerle
        if math.abs(err) < c.alignAngle then along = sDes * math.cos(math.rad(err)) end
      else
        -- yon hareketten tahmin ediliyor: yerinde donus gozlemlenemez, araba gibi ilerleyerek don
        along = sDes * math.max(c.motionMinThrust or 0.4, math.cos(math.rad(err)))
      end
      d:set("thrust", c.kThrust * (along - vF))
    elseif dist > c.arriveDist * 0.5 then
      -- yakin manevra: hedef ondeyse burnu, arkadaysa kuyrugu hedefe cevir; ileri/geri yaklas
      local toT = U.heading(dx, dz)
      local err = U.angleDiff(toT, h)
      wantH = math.abs(err) <= 90 and toT or (toT + 180) % 360
      d:set("thrust", c.kThrust * (sDes * math.cos(math.rad(err)) - vF))
    else
      wantH = opts.heading or h
      d:set("thrust", c.kThrust * (0 - vF))
    end
  end
  local yerr = U.angleDiff(wantH, h)
  if not self.drv.readHeading and self:hspeed() < 0.6 then
    -- yon hareketten tahmin ediliyorsa dururken donmek tahmini bozar
    d:set("yaw", 0)
  else
    d:set("yaw", c.kYaw * yerr - c.kYawD * self.yawRate)
  end
  return dist, dy
end

function F:arrived(target, opts)
  if not self.pos then return false end
  local c = self.c
  local dist = U.hdist(self.pos, target)
  local dy = math.abs(target.y - self.pos.y)
  local ok = dist <= (opts and opts.tol or c.arriveDist) and dy <= (opts and opts.tolY or c.arriveY)
    and self:speed() <= c.arriveSpeed
  if ok and opts and opts.heading and self.heading then
    ok = math.abs(U.angleDiff(opts.heading, self.heading)) < 8
  end
  return ok
end

return F
