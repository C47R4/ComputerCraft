-- Kargo / yakit seviye sensorleri. Hepsi 0..1 arasi doluluk orani dondurur.
--
-- Arac yapilandirmasinda:
--   sensors = {
--     cargo = "auto",                         -- aractaki tum envanterler (yakit sensorleri haric)
--     cargo = { "create:item_vault_0", { peripheral = "fluid_tank_2", capacity = 64000 } },
--     fuel  = { { type = "rsin", side = "left" } },   -- karsilastirici (comparator) sinyali 0..15
--   }
-- Envanter: doluluk = max(esya sayisi / (slot*64), dolu slot / slot)
-- Sivi tanki: tanks() toplami / capacity (capacity verilmezse tank "dolu/bos" diye okunamaz)
local S = {}
S.__index = S

local function isInv(p) return type(p.list) == "function" and type(p.size) == "function" end
local function isTank(p) return type(p.tanks) == "function" end

local function normalize(entry)
  if type(entry) == "string" then return { peripheral = entry } end
  return entry
end

local function readOne(e)
  if e.type == "rsin" then
    local dev = e.relay and peripheral.wrap(e.relay) or redstone
    return dev.getAnalogInput(e.side) / 15, 1
  end
  local p = peripheral.wrap(e.peripheral)
  if not p then return nil end
  if isInv(p) and not e.capacity then
    local size = p.size()
    if size == 0 then return 0, 0 end
    local used, count = 0, 0
    for _, it in pairs(p.list()) do used = used + 1; count = count + it.count end
    local r = math.max(count / (size * 64), used / size)
    return r, 1
  elseif isTank(p) then
    local amt = 0
    for _, t in pairs(p.tanks()) do amt = amt + (t.amount or 0) end
    if e.capacity then return math.min(1, amt / e.capacity), 1 end
    return amt > 0 and 1 or 0, 1
  end
  return nil
end

function S.new(vcfg)
  local self = setmetatable({ groups = {} }, S)
  local sc = vcfg.sensors or {}
  local fuelNames = {}
  for gname, list in pairs(sc) do
    if type(list) == "table" then
      local g = {}
      for _, e in ipairs(list) do
        e = normalize(e); g[#g + 1] = e
        if gname ~= "cargo" and e.peripheral then fuelNames[e.peripheral] = true end
      end
      self.groups[gname] = g
    end
  end
  if sc.cargo == "auto" then
    local g = {}
    for _, n in ipairs(peripheral.getNames()) do
      local p = peripheral.wrap(n)
      if p and not fuelNames[n] and isInv(p) then g[#g + 1] = { peripheral = n } end
    end
    self.groups.cargo = g
  end
  return self
end

function S:has(group) return self.groups[group] ~= nil and #self.groups[group] > 0 end

-- Grubun ortalama dolulugu (sensor yoksa nil)
function S:level(group)
  local g = self.groups[group]
  if not g or #g == 0 then return nil end
  local sum, w = 0, 0
  for _, e in ipairs(g) do
    local ok, r, wt = pcall(readOne, e)
    if ok and r then sum = sum + r * wt; w = w + wt end
  end
  if w == 0 then return nil end
  return sum / w
end

function S:all()
  local r = {}
  for n in pairs(self.groups) do r[n] = self:level(n) end
  return r
end

return S
