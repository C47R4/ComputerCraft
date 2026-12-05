-- Suru: en az 2 gruptan olusur. Gruplar ayni rotada, ust uste katmanlar halinde
-- (layerGap blok arayla) birlikte ilerler. Hicbir grup digerlerinden maxLag adimdan
-- fazla one gecmez. Bir grup eve donerse ya da durursa tum suru ona uyar.
--
--   yan gorunum (rota saga dogru):
--     grup 3  y+6  ==@==>
--     grup 2  y+3  ==@==>
--     grup 1  y    ==@==>
--
-- layerGap=3 iken her grup kendi y-1..y+1 bandini tarar, bantlar bosluksuz birlesir.
local U = require("lib.util")

local Swarm = {}
Swarm.__index = Swarm

Swarm.DEFAULTS = { layerGap = 3, maxLag = 2, length = 256, lookAhead = 5 }
Swarm.MIN_GROUPS = 2

function Swarm.new(ctl, name, data)
  local self = setmetatable({}, Swarm)
  self.ctl = ctl
  self.name = name
  self.groups = {}
  self.cfg = U.copy(Swarm.DEFAULTS)
  self.origin, self.heading = nil, nil
  self.state = "idle"
  self.msg = ""
  self.outpost = nil
  self.stateAt = U.now()
  if data then
    self.outpost = data.outpost
    self.auto, self.trip, self.returnWhy = data.auto, data.trip, data.returnWhy
    self.laneLen = data.laneLen
    self.groups = data.groups or {}
    U.merge(self.cfg, data.cfg)
    self.cfg.area = nil
    self.origin, self.heading = data.origin, data.heading
    local st = data.state or "idle"
    if st == "mining" or st == "deploying" or st == "recalling" then st = "paused" end
    self.state = st
  end
  return self
end

function Swarm:serialize()
  return { outpost = self.outpost, groups = self.groups, cfg = self.cfg, origin = self.origin, heading = self.heading, state = self.state,
    auto = self.auto, trip = self.trip, returnWhy = self.returnWhy, laneLen = self.laneLen }
end

function Swarm:log(msg) self.ctl.log("{" .. self.name .. "} " .. msg) end

function Swarm:setState(st, msg)
  if st ~= self.state then self.stateAt = U.now() end
  self.state = st
  if msg then self.msg = msg; self:log(msg) end
  if (st == "deploying" or st == "mining") and not self.trip and self.ctl.tripBegin then self.ctl.tripBegin(self) end
  self.ctl.dirty = true
end

function Swarm:groupList()
  local r = {}
  for _, n in ipairs(self.groups) do
    local g = self.ctl.units[n]
    if g then r[#r + 1] = g end
  end
  return r
end

function Swarm:validate()
  local gs = self:groupList()
  if #gs < Swarm.MIN_GROUPS then return false, "suru icin en az " .. Swarm.MIN_GROUPS .. " grup gerekli" end
  for _, g in ipairs(gs) do
    if g.kind ~= "group" then return false, g.name .. " bir grup degil" end
    local ok, err = g:validate()
    if not ok then return false, g.name .. ": " .. err end
  end
  return true
end

-- Gruplarin baslangic noktalarini katman katman hesapla
function Swarm:layout()
  local gs = self:groupList()
  local first = gs[1]:member("leader")
  local origin = self.origin or (first and U.copyPos(first.pos))
  if not origin then return false, "baslangic noktasi yok (origin ayarlayin)" end
  local heading = self.heading
  if heading == nil then heading = first and first.dir or 0 end
  self.origin, self.heading = origin, heading
  for i, g in ipairs(gs) do
    g.origin = { x = origin.x, y = origin.y + (i - 1) * self.cfg.layerGap, z = origin.z }
    g.heading = heading
    g.cfg.length = self.cfg.length
    g.laneLen = self.laneLen
    g.cfg.lookAhead = self.cfg.lookAhead
    g.outpost = self.outpost
  end
  return true
end

function Swarm:action(act, why)
  local gs = self:groupList()
  if act == "deploy" or act == "start" then
    local ok, err = self:validate()
    if not ok then return false, err end
    if act == "deploy" or self.state == "idle" or self.state == "parked" then
      ok, err = self:layout()
      if not ok then return false, err end
    end
    for _, g in ipairs(gs) do
      local ok2, err2 = self.ctl.unitAction(g, act)
      if not ok2 then return false, g.name .. ": " .. tostring(err2) end
    end
    self:setState(act == "deploy" and "deploying" or "mining", act == "deploy" and "Suru yerlesiyor" or "Suru kaziya basladi")
    return true
  elseif act == "pause" or act == "recall" or act == "stop" then
    for _, g in ipairs(gs) do self.ctl.unitAction(g, act, why) end
    if act == "recall" then self.returnWhy = why or "Geri cagrildi"; self.autoResume = false end
    self:setState(act == "recall" and "recalling" or "paused",
      ({ pause = "Duraklatildi", recall = "Geri cagriliyor", stop = "Acil durdurma" })[act])
    return true
  end
  return false, "bilinmeyen eylem"
end

-- Grup bir adim ilerleyebilir mi? (katmanlar birlikte ilerler)
function Swarm:canAdvance(g)
  for _, o in ipairs(self:groupList()) do
    if o ~= g then
      if o.state ~= "mining" and not o.routeDone then return false end
      if g.s >= o.s + self.cfg.maxLag then return false end
    end
  end
  return true
end

local ACTIVE = { mining = true, deploying = true }

function Swarm:run()
  while not self.deleted do
    os.sleep(1)
    local gs = self:groupList()
    if ACTIVE[self.state] and #gs > 0 then
      for _, g in ipairs(gs) do
        if g.state == "recalling" then
          local resume = g.autoResume and self.outpost ~= nil
          self:log(g.name .. " eve donuyor: tum suru geri cagriliyor" .. (resume and " (karakol hizmetinden sonra devam)" or ""))
          local why = g.name .. ": " .. tostring(g.returnWhy or "eve donus")
          self:action("recall", why)
          self.autoResume = resume
          break
        elseif g.state == "paused" or g.state == "error" or g.state == "idle" then
          self:action("pause")
          self:setState("paused", g.name .. " durdu: " .. tostring(g.msg))
          break
        end
      end
    end
    if #gs > 0 then
      local all = function(st)
        for _, g in ipairs(gs) do if g.state ~= st then return false end end
        return true
      end
      if self.state ~= "parked" and all("parked") then
        if self.ctl.tripEnd then self.ctl.tripEnd(self, self.returnWhy or "Eve donuldu") end
        self.returnWhy = nil
        if self.autoResume then
          self.autoResume = false
          self:log("Karakol hizmeti bitti, suru kaldigi yerden devam ediyor")
          local ok, err = self:action("start")
          if not ok then self:setState("paused", "Devam edilemedi: " .. tostring(err)) end
        else
          self:setState("parked", "Suru eve dondu")
        end
      elseif self.state == "deploying" and all("ready") then self:setState("ready", "Suru hazir")
      elseif self.state == "deploying" and all("mining") then self:setState("mining", "Suru kaziya basladi") end
    end
  end
end

return Swarm
