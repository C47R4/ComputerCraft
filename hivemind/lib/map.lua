-- 3 boyutlu harita deposu (kontrolcu).
-- Chunk bazli seyrek tablo; her chunk /hivemap/<cx>_<cz>.dat dosyasina yazilir.
-- Blok adlari palete (palette.txt) kaydedilir, hucrelerde sadece numara tutulur.
local U = require("lib.util")

local Map = {
  chunks = {},
  pal = {},
  palIdx = {},
  dir = "/hivemap",
  dirtyPal = false,
  known = 0,
  bounds = nil,   -- bilinen hucrelerin sinir kutusu {x1,y1,z1,x2,y2,z2} (3B goruntuleyici icin)
  -- Degisiklik damgalari (cep bilgisayari haritasini esitlemek icin): chunk -> son degisiklik (os.epoch ms).
  -- Kalicidir (stamps.txt). Katman bazli damgalar (ch.ys[y]) sadece bellekte tutulur.
  stamps = {},
  dirtyStamps = false,
}

function Map.init(dir)
  Map.dir = dir or Map.dir
  if not fs.exists(Map.dir) then fs.makeDir(Map.dir) end
  local pf = fs.combine(Map.dir, "palette.txt")
  if fs.exists(pf) then
    local f = fs.open(pf, "r")
    local line = f.readLine()
    while line do
      Map.pal[#Map.pal + 1] = line
      Map.palIdx[line] = #Map.pal
      line = f.readLine()
    end
    f.close()
  end
  local sf = fs.combine(Map.dir, "stamps.txt")
  if fs.exists(sf) then
    local f = fs.open(sf, "r")
    local line = f.readLine()
    while line do
      local k, t = line:match("^(%-?%d+_%-?%d+)=(%d+)$")
      if k then Map.stamps[k] = tonumber(t) end
      line = f.readLine()
    end
    f.close()
  end
  -- damgasi olmayan eski chunk dosyalari: "en eski" damga
  if fs.list then
    for _, name in ipairs(fs.list(Map.dir)) do
      local k = name:match("^(%-?%d+_%-?%d+)%.dat$")
      if k and not Map.stamps[k] then Map.stamps[k] = 1; Map.dirtyStamps = true end
    end
  end
end

local function palId(name)
  local id = Map.palIdx[name]
  if not id then
    id = #Map.pal + 1
    Map.pal[id] = name
    Map.palIdx[name] = id
    Map.dirtyPal = true
  end
  return id
end

local function ckey(cx, cz) return cx .. "_" .. cz end

local function lidx(x, y, z)
  return ((y + 64) * 16 + (z % 16)) * 16 + (x % 16)
end

local function getChunk(cx, cz)
  local k = ckey(cx, cz)
  local ch = Map.chunks[k]
  if ch then return ch end
  ch = { cells = {}, dirty = false }
  local path = fs.combine(Map.dir, k .. ".dat")
  if fs.exists(path) then
    local f = fs.open(path, "r")
    local data = f.readAll() or ""
    f.close()
    for i, id in data:gmatch("(%d+)=(%d+)") do
      ch.cells[tonumber(i)] = tonumber(id)
      Map.known = Map.known + 1
    end
  end
  Map.chunks[k] = ch
  return ch
end

function Map.set(x, y, z, name)
  local cx, cz = math.floor(x / 16), math.floor(z / 16)
  local ch = getChunk(cx, cz)
  local i = lidx(x, y, z)
  local id = palId(name)
  local old = ch.cells[i]
  if old == id then return false end
  if not old then Map.known = Map.known + 1 end
  ch.cells[i] = id
  local b = Map.bounds
  if not b then Map.bounds = { x1 = x, y1 = y, z1 = z, x2 = x, y2 = y, z2 = z }
  else
    if x < b.x1 then b.x1 = x elseif x > b.x2 then b.x2 = x end
    if y < b.y1 then b.y1 = y elseif y > b.y2 then b.y2 = y end
    if z < b.z1 then b.z1 = z elseif z > b.z2 then b.z2 = z end
  end
  ch.dirty = true
  local t = os.epoch("utc")
  ch.ys = ch.ys or {}
  ch.ys[y] = t
  ch.stamp = t
  Map.stamps[ckey(cx, cz)] = t
  Map.dirtyStamps = true
  return true
end

-- since'ten (ms) sonra degisen chunk'lar: { {k = "cx_cz", s = damga}, ... }
function Map.changedSince(since)
  local r = {}
  for k, t in pairs(Map.stamps) do
    if t > (since or 0) then r[#r + 1] = { k = k, s = t } end
  end
  return r
end

-- Bir chunk'in since'ten sonra degisen katmanlari: { [y] = { [li] = paletId } }, li = (z%16)*16 + x%16
-- Katman damgasi bilinmiyorsa (kontrolcu yeniden basladi) chunk damgasina bakilir.
function Map.layers(cx, cz, since)
  local ch = getChunk(cx, cz)
  since = since or 0
  local cstamp = Map.stamps[ckey(cx, cz)] or 1
  local ys = ch.ys or {}
  local out = {}
  for i, id in pairs(ch.cells) do
    local y = math.floor(i / 256) - 64
    local t = ys[y] or cstamp
    if t > since then
      local L = out[y]
      if not L then L = {}; out[y] = L end
      L[i % 256] = id
    end
  end
  return out, cstamp
end

function Map.get(x, y, z)
  if type(x) == "table" then x, y, z = x.x, x.y, x.z end
  local ch = getChunk(math.floor(x / 16), math.floor(z / 16))
  local id = ch.cells[lidx(x, y, z)]
  return id and Map.pal[id] or nil
end

-- Hizli erisim icin (3B goruntuleyici): chunk hucre tablosu, indeks = ((y+64)*16 + z%16)*16 + x%16
function Map.cells(cx, cz)
  return getChunk(cx, cz).cells
end

function Map.passable(x, y, z)
  local n = Map.get(x, y, z)
  return n ~= nil and U.PASSABLE[n] == true
end

function Map.save()
  if Map.dirtyStamps then
    local parts = {}
    for k, t in pairs(Map.stamps) do parts[#parts + 1] = k .. "=" .. string.format("%d", t) end
    local f = fs.open(fs.combine(Map.dir, "stamps.txt"), "w")
    f.write(table.concat(parts, "\n"))
    f.close()
    Map.dirtyStamps = false
  end
  if Map.dirtyPal then
    local f = fs.open(fs.combine(Map.dir, "palette.txt"), "w")
    for _, n in ipairs(Map.pal) do f.writeLine(n) end
    f.close()
    Map.dirtyPal = false
  end
  for k, ch in pairs(Map.chunks) do
    if ch.dirty then
      local parts = {}
      for i, id in pairs(ch.cells) do parts[#parts + 1] = i .. "=" .. id end
      local f = fs.open(fs.combine(Map.dir, k .. ".dat"), "w")
      f.write(table.concat(parts, " "))
      f.close()
      ch.dirty = false
    end
  end
end

-- Haritadaki cevherleri say (yuklu chunklar icin)
function Map.oreStats(isOre)
  local stats = {}
  for _, ch in pairs(Map.chunks) do
    for _, id in pairs(ch.cells) do
      local n = Map.pal[id]
      if isOre(n) then stats[n] = (stats[n] or 0) + 1 end
    end
  end
  return stats
end

return Map
