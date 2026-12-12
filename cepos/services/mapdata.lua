-- Harita verisi: kontrolcunun haritasinin pocket'taki kopyasi (/pmap) ve esitlemesi.
-- Her chunk bir dosya: ilk satir damga (kontrolcunun son degisiklik zamani), sonra "y:katman"
-- satirlari. Katman 256 hucrelik RLE: [adet][deger][deger] (33..126 arasi karakterler).
-- Degerler yerel palet numarasi (palette.txt).
--   mapdata.get(x, y, z) -> blok adi | nil,  mapdata.styles[ad] = { color, sym, list }
--   mapdata.count (diskteki chunk), mapdata.syncText() -> ust cubuk yazisi, renk
--   mapdata.setCenter(p) : harita uygulamasi baktigi yeri bildirir (once oranin chunk'lari iner)
-- On plandaki uygulamanin tanimi mapSync = true ise sik, degilse seyrek esitler.
local DIR = "/pmap"
local MIN_FREE = 32 * 1024   -- diskte bundan az yer kalinca uzak chunk'lar silinir
local B0, BASE = 33, 94

local PM = {
  title = "Harita verisi",
  pal = {}, palIdx = {}, dirtyPal = false,
  chunks = {},      -- k -> { stamp, layers = { [y] = kodlu } }
  count = 0,
  dec = {}, decN = 0,
  styles = {}, stylesAt = 0,
  want = {}, skip = {},
  pending = nil,    -- { k, at }
  indexNow = 0, indexSent = 0, indexPending = nil,
  diskFull = false, evicted = 0,
  center = nil,
}

local function encode(vals)
  local out = {}
  local i = 0
  while i < 256 do
    local v = vals[i] or 0
    local n = 1
    while i + n < 256 and n < BASE and (vals[i + n] or 0) == v do n = n + 1 end
    out[#out + 1] = string.char(B0 + n - 1, B0 + math.floor(v / BASE), B0 + v % BASE)
    i = i + n
  end
  return table.concat(out)
end

local function decode(s)
  local vals, i = {}, 0
  for p = 1, #s - 2, 3 do
    local n = s:byte(p) - B0 + 1
    local v = (s:byte(p + 1) - B0) * BASE + (s:byte(p + 2) - B0)
    if v ~= 0 then for j = i, i + n - 1 do vals[j] = v end end
    i = i + n
  end
  return vals
end

local function ckey(cx, cz) return cx .. "_" .. cz end
local function kparse(k)
  local a, b = k:match("^(-?%d+)_(-?%d+)$")
  return tonumber(a), tonumber(b)
end

local function palId(name)
  local id = PM.palIdx[name]
  if id then return id end
  if #PM.pal >= BASE * BASE - 1 then return 0 end
  id = #PM.pal + 1
  PM.pal[id], PM.palIdx[name] = name, id
  PM.dirtyPal = true
  return id
end

local function savePal()
  if not PM.dirtyPal then return end
  local f = fs.open(fs.combine(DIR, "palette.txt"), "w")
  if not f then return end
  for _, n in ipairs(PM.pal) do f.writeLine(n) end
  f.close()
  PM.dirtyPal = false
end

-- Bir hucredeki blok adi (bilinmiyorsa nil)
function PM.get(x, y, z)
  local k = ckey(math.floor(x / 16), math.floor(z / 16))
  local ch = PM.chunks[k]
  local s = ch and ch.layers[y]
  if not s then return nil end
  local dk = k .. "|" .. y
  local vals = PM.dec[dk]
  if not vals then
    if PM.decN > 300 then PM.dec, PM.decN = {}, 0 end
    vals = decode(s)
    PM.dec[dk], PM.decN = vals, PM.decN + 1
  end
  local v = vals[(z % 16) * 16 + x % 16]
  return v and PM.pal[v]
end

-- Esitleme merkezi: once sen (GPS), yoksa haritanin baktigi yer
local function syncCenter()
  return OS.svc.gps.me or PM.center or { x = 0, z = 0 }
end

function PM.setCenter(p) PM.center = p end

-- Disk dolarsa merkeze en uzak chunk'lari sil
local function makeRoom(center, keep)
  if not fs.getFreeSpace or fs.getFreeSpace(DIR) >= MIN_FREE then PM.diskFull = false; return true end
  local ccx, ccz = math.floor(center.x / 16), math.floor(center.z / 16)
  while fs.getFreeSpace(DIR) < MIN_FREE do
    local far, fd
    for k in pairs(PM.chunks) do
      local cx, cz = kparse(k)
      local d = math.max(math.abs(cx - ccx), math.abs(cz - ccz))
      if k ~= keep and d > 3 and (not fd or d > fd) then far, fd = k, d end
    end
    if not far then PM.diskFull = true; return false end
    fs.delete(fs.combine(DIR, far .. ".dat"))
    PM.chunks[far] = nil
    PM.count = PM.count - 1
    PM.skip[far] = true
    PM.evicted = PM.evicted + 1
  end
  PM.diskFull = false
  return true
end

local function saveChunk(k)
  local ch = PM.chunks[k]
  local lines = { string.format("%d", ch.stamp) }
  for y, s in pairs(ch.layers) do lines[#lines + 1] = y .. ":" .. s end
  local f = fs.open(fs.combine(DIR, k .. ".dat"), "w")
  if not f then PM.diskFull = true; return end
  f.write(table.concat(lines, "\n"))
  f.close()
end

-- Kontrolcuden gelen chunk: degisen katmanlari yerel palete cevirip yaz
local function merge(msg)
  local k = msg.k
  local ch = PM.chunks[k]
  if not ch then
    ch = { stamp = 0, layers = {} }
    PM.chunks[k] = ch
    PM.count = PM.count + 1
  end
  for y, s in pairs(msg.layers or {}) do
    local vals, loc = decode(s), {}
    for i, v in pairs(vals) do
      local name = msg.pal and msg.pal[v]
      if name then loc[i] = palId(name) end
    end
    ch.layers[y] = encode(loc)
    PM.dec[k .. "|" .. y] = nil
  end
  ch.stamp = msg.stamp or ch.stamp
  savePal()
  if makeRoom(syncCenter(), k) then saveChunk(k) end
end

local function load()
  if not fs.exists(DIR) then fs.makeDir(DIR) end
  local pf = fs.combine(DIR, "palette.txt")
  if fs.exists(pf) then
    local f = fs.open(pf, "r")
    local line = f.readLine()
    while line do
      PM.pal[#PM.pal + 1] = line
      PM.palIdx[line] = #PM.pal
      line = f.readLine()
    end
    f.close()
  end
  PM.styles = U.readTable(fs.combine(DIR, "styles.db")) or {}
  for _, name in ipairs(fs.list(DIR)) do
    local k = name:match("^(%-?%d+_%-?%d+)%.dat$")
    if k then
      local f = fs.open(fs.combine(DIR, name), "r")
      local ch = { stamp = tonumber(f.readLine() or "0") or 0, layers = {} }
      local line = f.readLine()
      while line do
        local y, data = line:match("^(-?%d+):(.*)$")
        if y then ch.layers[tonumber(y)] = data end
        line = f.readLine()
      end
      f.close()
      PM.chunks[k] = ch
      PM.count = PM.count + 1
    end
  end
end

local function active() local d = OS.fgDef(); return d and d.mapSync end

-- Sonraki eksik chunk'i iste (merkeze en yakin once)
local function pump(t)
  local hive = OS.svc.hive
  if not hive.connected() then return end
  if PM.pending and t - PM.pending.at < 5 then return end
  PM.pending = nil
  local c = syncCenter()
  local ccx, ccz = math.floor(c.x / 16), math.floor(c.z / 16)
  local best, bd
  for k in pairs(PM.want) do
    local cx, cz = kparse(k)
    if cx then
      local d = math.max(math.abs(cx - ccx), math.abs(cz - ccz))
      if (not PM.skip[k] or d <= 3) and (not bd or d < bd) then best, bd = k, d end
    else
      PM.want[k] = nil
    end
  end
  if best then
    local cx, cz = kparse(best)
    local ch = PM.chunks[best]
    PM.pending = { k = best, at = t }
    hive.ask({ t = "v_chunk", cx = cx, cz = cz, since = ch and ch.stamp or 0 })
  end
end

function PM.start()
  load()
  local hive = OS.svc.hive
  hive.onMsg("v_index", function(msg)
    PM.indexPending = nil
    PM.indexNow = msg.now or PM.indexNow
    for _, e in ipairs(msg.list or {}) do
      local ch = PM.chunks[e.k]
      if not ch or (ch.stamp or 0) < e.s then PM.want[e.k] = true end
    end
    if msg.styles then
      PM.styles, PM.stylesAt = msg.styles, U.now()
      U.writeTable(fs.combine(DIR, "styles.db"), PM.styles)
    end
    pump(U.now())
    return active()
  end)
  hive.onMsg("v_chunk", function(msg)
    if PM.pending and PM.pending.k == msg.k then PM.pending = nil end
    PM.want[msg.k] = nil
    merge(msg)
    pump(U.now())
    return active()
  end)
end

function PM.tick(t)
  local hive = OS.svc.hive
  if not hive.ctl then return end
  local every = active() and 2 or 6
  if (not PM.indexPending or t - PM.indexSent > 8) and t - PM.indexSent >= every then
    PM.indexSent = t
    PM.indexPending = hive.ask({ t = "v_index", since = PM.indexNow > 0 and (PM.indexNow - 3000) or 0,
      styles = t - PM.stylesAt > 60 or nil })
  end
  pump(t)
end

function PM.wantCount()
  local n = 0
  for _ in pairs(PM.want) do n = n + 1 end
  return n
end

-- Ust cubuk icin: "DISK DOLU" / "senk 3" / "782ch" ya da baglanti durumu
function PM.syncText()
  if PM.diskFull then return "DISK DOLU", colors.red end
  if not OS.svc.hive.connected() then return OS.svc.hive.connText() end
  local n = PM.wantCount()
  if n > 0 then return "senk " .. n, colors.yellow end
  return PM.count .. "ch", colors.lime
end

function PM.status()
  local t = PM.count .. " chunk"
  if PM.diskFull then return t .. ", DISK DOLU", colors.red end
  local n = PM.wantCount()
  return n > 0 and (t .. ", " .. n .. " bekliyor") or t, colors.lime
end

return PM
