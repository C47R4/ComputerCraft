-- Aerofleet yardimci fonksiyonlar
local U = {}

function U.clamp(v, a, b) if v < a then return a elseif v > b then return b end return v end

function U.round(v, d)
  local m = 10 ^ (d or 0)
  return math.floor(v * m + 0.5) / m
end

-- Aci farki (derece), -180..180
function U.angleDiff(a, b)
  local d = (a - b) % 360
  if d > 180 then d = d - 360 end
  return d
end

-- Yon acisi: 0 = dogu (+x), 90 = guney (+z), 180 = bati, 270 = kuzey
function U.heading(dx, dz) return math.deg(math.atan2 and math.atan2(dz, dx) or math.atan(dz, dx)) % 360 end

function U.hdist(a, b) local dx, dz = b.x - a.x, b.z - a.z; return math.sqrt(dx * dx + dz * dz) end
function U.dist(a, b)
  local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function U.vec(x, y, z) return { x = x, y = y, z = z } end
function U.copy(p) if not p then return nil end return { x = p.x, y = p.y, z = p.z } end

function U.fmtPos(p)
  if not p then return "?" end
  return string.format("%d,%d,%d", math.floor(p.x + 0.5), math.floor(p.y + 0.5), math.floor(p.z + 0.5))
end

function U.now() return os.epoch and os.epoch("utc") / 1000 or os.clock() end

function U.deepcopy(t)
  if type(t) ~= "table" then return t end
  local r = {}
  for k, v in pairs(t) do r[k] = U.deepcopy(v) end
  return r
end

-- "a b 'c d'" -> {"a","b","c d"}
function U.split(s)
  local out = {}
  local i = 1
  while i <= #s do
    local c = s:sub(i, i)
    if c:match("%s") then i = i + 1
    elseif c == '"' or c == "'" then
      local j = s:find(c, i + 1, true) or (#s + 1)
      out[#out + 1] = s:sub(i + 1, j - 1); i = j + 1
    else
      local j = s:find("%s", i) or (#s + 1)
      out[#out + 1] = s:sub(i, j - 1); i = j
    end
  end
  return out
end

function U.loadFile(path, default)
  if not fs.exists(path) then return default end
  local f = fs.open(path, "r")
  local d = textutils.unserialize(f.readAll())
  f.close()
  if d == nil then return default end
  return d
end

function U.saveFile(path, data)
  fs.makeDir(fs.getDir(path))
  local tmp = path .. ".tmp"
  local f = fs.open(tmp, "w")
  f.write(textutils.serialize(data))
  f.close()
  if fs.exists(path) then fs.delete(path) end
  fs.move(tmp, path)
end

function U.pad(s, n)
  s = tostring(s)
  if #s >= n then return s:sub(1, n) end
  return s .. string.rep(" ", n - #s)
end

return U
