-- Hivemind ortak yardimci fonksiyonlar
local U = {}

-- Yonler: 0=kuzey(-z) 1=dogu(+x) 2=guney(+z) 3=bati(-x)
U.DIRS = {
  [0] = { x = 0, z = -1 },
  [1] = { x = 1, z = 0 },
  [2] = { x = 0, z = 1 },
  [3] = { x = -1, z = 0 },
}
local DIR_NAMES = { [0] = "north", [1] = "east", [2] = "south", [3] = "west" }
local DIR_PARSE = {
  north = 0, n = 0, kuzey = 0, ["0"] = 0,
  east = 1, e = 1, dogu = 1, ["1"] = 1,
  south = 2, s = 2, guney = 2, ["2"] = 2,
  west = 3, w = 3, bati = 3, ["3"] = 3,
}

-- Haritada "gecilebilir" sayilan bloklar (kisa isimler)
U.PASSABLE = { air = true, cave_air = true, void_air = true, water = true, lava = true }

function U.dirName(d) return d and DIR_NAMES[d % 4] or "?" end

function U.parseDir(s)
  if type(s) == "number" then return s % 4 end
  if s == nil then return nil end
  return DIR_PARSE[tostring(s):lower()]
end

function U.dirFromDelta(dx, dz)
  for d = 0, 3 do
    local v = U.DIRS[d]
    if v.x == dx and v.z == dz then return d end
  end
  return nil
end

function U.copyPos(p)
  if not p then return nil end
  return { x = p.x, y = p.y, z = p.z }
end

function U.eq(a, b)
  return a ~= nil and b ~= nil and a.x == b.x and a.y == b.y and a.z == b.z
end

function U.key(x, y, z)
  if type(x) == "table" then return x.x .. "," .. x.y .. "," .. x.z end
  return x .. "," .. y .. "," .. z
end

function U.unkey(k)
  local x, y, z = k:match("^(-?%d+),(-?%d+),(-?%d+)$")
  return { x = tonumber(x), y = tonumber(y), z = tonumber(z) }
end

function U.manhattan(a, b)
  return math.abs(a.x - b.x) + math.abs(a.y - b.y) + math.abs(a.z - b.z)
end

function U.chunk(p)
  return math.floor(p.x / 16), math.floor(p.z / 16)
end

function U.sign(v)
  if v > 0 then return 1 elseif v < 0 then return -1 end
  return 0
end

function U.clamp(v, a, b)
  if v < a then return a elseif v > b then return b end
  return v
end

-- "minecraft:diamond_ore" -> "diamond_ore", modlu bloklar oldugu gibi kalir
function U.short(name)
  return (tostring(name):gsub("^minecraft:", ""))
end

function U.blockPart(name)
  return tostring(name):match(":(.+)$") or tostring(name)
end

function U.matchAny(name, patterns)
  for _, p in ipairs(patterns) do
    if name:find(p) then return true end
  end
  return false
end

function U.copy(t)
  if type(t) ~= "table" then return t end
  local r = {}
  for k, v in pairs(t) do r[k] = U.copy(v) end
  return r
end

function U.merge(dst, src)
  if type(src) ~= "table" then return dst end
  for k, v in pairs(src) do dst[k] = v end
  return dst
end

function U.now()
  return os.epoch("utc") / 1000
end

function U.online(m, limit)
  return m ~= nil and m.lastSeen ~= nil and (U.now() - m.lastSeen) < (limit or 15)
end

-- Sure: 45 -> "45 sn", 200 -> "3 dk", 4500 -> "1 sa 15 dk"
function U.dur(sec)
  sec = math.max(0, math.floor(sec or 0))
  if sec < 60 then return sec .. " sn" end
  if sec < 3600 then return math.floor(sec / 60) .. " dk" end
  local h, m = math.floor(sec / 3600), math.floor(sec % 3600 / 60)
  return h .. " sa" .. (m > 0 and (" " .. m .. " dk") or "")
end

-- 12345 -> "12.345"
function U.num(n)
  local s = tostring(math.floor((n or 0) + 0.5))
  local neg = s:sub(1, 1) == "-"
  if neg then s = s:sub(2) end
  s = s:reverse():gsub("(%d%d%d)", "%1."):reverse():gsub("^%.", "")
  return (neg and "-" or "") .. s
end

function U.split(s)
  local r = {}
  for w in tostring(s):gmatch("%S+") do r[#r + 1] = w end
  return r
end

return U
