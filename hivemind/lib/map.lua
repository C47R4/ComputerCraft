-- 3 boyutlu harita deposu (kontrolcu).
-- Chunk bazli seyrek tablo; her chunk /hivemap/<cx>_<cz>.dat dosyasina yazilir.
-- Blok adlari palete (palette.txt) kaydedilir, hucrelerde sadece numara tutulur.
--
-- Dosya bicimi (HM2, ikili): ardisik ayni bloklar tek kayit olarak yazilir:
--   "HM2\n" + { varint(bosluk), varint(uzunluk), varint(paletId) }...
-- Tunel ve tarama duvarlari uzun ayni-blok dizileri oldugu icin eski metin bicimine gore
-- kat kat kucuktur (bilgisayarin 1 MB diski dolmasin). Eski metin dosyalari acilista cevrilir.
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

local MAGIC = "HM2\n"

local function encode(cells)
  local idx = {}
  for i in pairs(cells) do idx[#idx + 1] = i end
  table.sort(idx)
  local out, buf = {}, {}
  local char, floor = string.char, math.floor
  local function varint(n)
    while n >= 128 do buf[#buf + 1] = char(n % 128 + 128); n = floor(n / 128) end
    buf[#buf + 1] = char(n)
  end
  local prev, k = 0, 1
  while k <= #idx do
    local start = idx[k]
    local id = cells[start]
    local j = k
    while idx[j + 1] == idx[j] + 1 and cells[idx[j + 1]] == id do j = j + 1 end
    varint(start - prev); varint(j - k + 1); varint(id)
    prev = idx[j] + 1
    k = j + 1
    if #buf > 4096 then out[#out + 1] = table.concat(buf); buf = {} end
  end
  out[#out + 1] = table.concat(buf)
  return MAGIC .. table.concat(out)
end

-- data -> cells; donus: hucre sayisi
local function decode(data, cells)
  local n = 0
  if data:sub(1, #MAGIC) == MAGIC then
    local p, len, byte = #MAGIC + 1, #data, string.byte
    local function rd()
      local v, mul = 0, 1
      while true do
        local b = byte(data, p)
        p = p + 1
        if not b then return nil end
        if b >= 128 then v = v + (b - 128) * mul; mul = mul * 128 else return v + b * mul end
      end
    end
    local pos = 0
    while p <= len do
      local d, l, id = rd(), rd(), rd()
      if not (d and l and id) then break end
      local s = pos + d
      for i = s, s + l - 1 do cells[i] = id end
      n = n + l
      pos = s + l
    end
  else
    -- eski metin bicimi: "i=id i=id ..."
    for i, id in data:gmatch("(%d+)=(%d+)") do
      cells[tonumber(i)] = tonumber(id)
      n = n + 1
    end
  end
  return n
end

local function readFile(path)
  local f = fs.open(path, "rb")
  if not f then return nil end
  local data = f.readAll() or ""
  f.close()
  return data
end

local function writeFile(path, data)
  local f = fs.open(path, "wb")
  if not f then error("yazilamadi: " .. path, 0) end
  local ok, err = pcall(f.write, data)
  f.close()
  if not ok then error(err, 0) end
end

-- Eski metin bicimindeki chunk dosyalarini ikili bicime cevir (yer acar)
local function convertOld()
  if not fs.list then return end
  local n, saved = 0, 0
  for _, name in ipairs(fs.list(Map.dir)) do
    if name:match("^%-?%d+_%-?%d+%.dat$") then
      local path = fs.combine(Map.dir, name)
      local data = readFile(path)
      if data and data ~= "" and data:sub(1, #MAGIC) ~= MAGIC then
        local cells = {}
        decode(data, cells)
        local enc = encode(cells)
        local ok = pcall(writeFile, path, enc)
        if ok then
          n = n + 1
          saved = saved + #data - #enc
        end
        if n % 10 == 0 then os.queueEvent("hm_yield"); os.pullEvent("hm_yield") end
      end
    end
  end
  if n > 0 then print(("Harita yeni bicime cevrildi: %d dosya, %d KB yer acildi"):format(n, math.floor(saved / 1024))) end
end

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
  convertOld()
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
    local data = readFile(path)
    if data then Map.known = Map.known + decode(data, ch.cells) end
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

-- Donus: true | false, hata (disk dolu olabilir; yazilamayan chunk'lar bellekte kalir, sonra tekrar denenir)
function Map.save()
  local firstErr
  local function try(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok and not firstErr then firstErr = tostring(err) end
    return ok
  end
  if Map.dirtyPal then
    if try(writeFile, fs.combine(Map.dir, "palette.txt"), table.concat(Map.pal, "\n") .. "\n") then Map.dirtyPal = false end
  end
  for k, ch in pairs(Map.chunks) do
    if ch.dirty then
      if try(writeFile, fs.combine(Map.dir, k .. ".dat"), encode(ch.cells)) then ch.dirty = false end
    end
  end
  if Map.dirtyStamps then
    local parts = {}
    for k, t in pairs(Map.stamps) do parts[#parts + 1] = k .. "=" .. string.format("%d", t) end
    if try(writeFile, fs.combine(Map.dir, "stamps.txt"), table.concat(parts, "\n")) then Map.dirtyStamps = false end
  end
  if firstErr then return false, firstErr end
  return true
end

-- Disk dolarken yer acmak icin: keep(y, ad) false donen hucreleri tum chunk'lardan sil.
-- Donus: silinen hucre sayisi
function Map.prune(keep)
  if fs.list then
    for _, name in ipairs(fs.list(Map.dir)) do
      local cx, cz = name:match("^(%-?%d+)_(%-?%d+)%.dat$")
      if cx then getChunk(tonumber(cx), tonumber(cz)) end
    end
  end
  local removed = 0
  -- anahtarlari once kopyala: arada yield edilirken baska gorevler yeni chunk ekleyebilir
  local keys = {}
  for k in pairs(Map.chunks) do keys[#keys + 1] = k end
  for _, k in ipairs(keys) do
    local ch = Map.chunks[k]
    local n = 0
    for i, id in pairs(ch.cells) do
      if not keep(math.floor(i / 256) - 64, Map.pal[id]) then ch.cells[i] = nil; n = n + 1 end
    end
    if n > 0 then
      ch.dirty = true
      removed = removed + n
      Map.known = Map.known - n
      local t = os.epoch("utc")
      ch.stamp, ch.ys = t, {}
      Map.stamps[k] = t
      Map.dirtyStamps = true
    end
    os.queueEvent("hm_yield"); os.pullEvent("hm_yield")
  end
  return removed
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
