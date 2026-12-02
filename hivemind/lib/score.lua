-- Sefer istatistikleri ve skor tablosu (tamamen gorsel, ise biraz eglence katmak icin).
--
-- Her turtle icin kontrolcu birikimli sayaclar tutar (m.acc): kirilan blok, cevher, damar,
-- aktarilan yakit, yurunen yol, aktif sure, harcanan yakit, karakola birakilan esya.
-- Bir ekip karakoldan cikinca "sefer" baslar (sayaclarin anlik kopyasi alinir); karakola
-- donunce (durduruldu, yakit/envanter, rota bitti) fark alinir ve sefer raporu olusur.
local U = require("lib.util")

local S = { reports = {}, unseen = 0 }
S.FILE = "/hivemind/reports.db"
S.MAX = 30
S.FIELDS = { "mined", "ores", "veins", "fed", "dist", "time", "fuelUsed", "dep" }

-- Puanlar (sadece gosterim)
S.PTS = {
  mined = 1,      -- kirilan blok basina
  ores = 10,      -- kazilan cevher (focus) basina
  veins = 25,     -- bitirilen damar basina
  fed = 8,        -- baska turtle'a aktarilan komur basina
  dist = 0.2,     -- yurunen blok basina
  guard = 2,      -- loader: chunk yukleyerek gecen dakika basina
}

function S.acc(m)
  m.acc = m.acc or {}
  for _, k in ipairs(S.FIELDS) do m.acc[k] = m.acc[k] or 0 end
  return m.acc
end

-- Ajan sayaclari her acilista sifirdan baslar; artisi birikime ekle
local function counter(m, a, field, raw)
  if type(raw) ~= "number" then return end
  local key = "raw_" .. field
  local last = m[key]
  if last ~= nil then a[field] = a[field] + ((raw >= last) and (raw - last) or raw) end
  m[key] = raw
end

-- Turtle durum bildirimi (hb/hello). active: ekibi su an calisiyor mu
function S.onStatus(m, msg, active, dt)
  local a = S.acc(m)
  counter(m, a, "mined", msg.mined)
  counter(m, a, "ores", msg.ores)
  if active and dt and dt > 0 and dt < 10 then a.time = a.time + dt end
end

-- Konum degisti: yolu say (GPS sicramalarini sayma)
function S.onPos(m, old, new)
  if not (old and new) then return end
  local d = U.manhattan(old, new)
  if d > 0 and d <= 64 then local a = S.acc(m); a.dist = a.dist + d end
end

function S.onFuel(m, old, new)
  if type(old) == "number" and type(new) == "number" and new < old and old - new < 5000 then
    local a = S.acc(m); a.fuelUsed = a.fuelUsed + (old - new)
  end
end

function S.add(m, field, n)
  local a = S.acc(m)
  a[field] = a[field] + (n or 1)
end

function S.points(r)
  local P = S.PTS
  local p = (r.mined or 0) * P.mined + (r.ores or 0) * P.ores + (r.veins or 0) * P.veins + (r.fed or 0) * P.fed
    + math.floor((r.dist or 0) * P.dist)
  if r.kind == "loader" then p = p + math.floor((r.time or 0) / 60 * P.guard) end
  return math.floor(p)
end

-- Ekibin turtle'lari: { {m=, slot=, group=}, ... }
function S.team(ctl, e)
  local list = {}
  local units = ctl.isSwarm(e) and e:groupList() or { e }
  for _, u in ipairs(units) do
    for _, slot in ipairs(u:slotList()) do
      local m = u:member(slot)
      if m then list[#list + 1] = { m = m, slot = slot, group = ctl.isSwarm(e) and u.name or nil } end
    end
  end
  return list
end

function S.tripBegin(ctl, e)
  local T = { start = U.now(), snap = {} }
  for _, t in ipairs(S.team(ctl, e)) do
    T.snap[t.m.id] = { slot = t.slot, group = t.group, kind = t.m.kind, a = U.copy(S.acc(t.m)) }
  end
  e.trip = T
end

-- Seferi bitir, rapor olustur. Bos/cok kisa seferler rapor uretmez.
function S.tripEnd(ctl, e, why)
  local T = e.trip
  e.trip = nil
  if type(T) ~= "table" or not T.start then return nil end
  local r = { name = e.name, team = ctl.isSwarm(e) and "suru" or e.kind, why = why or "-", start = T.start,
    dur = U.now() - T.start, date = os.date and os.date("%d.%m %H:%M") or "", rows = {}, tot = {} }
  for _, k in ipairs(S.FIELDS) do r.tot[k] = 0 end
  r.tot.points = 0
  for id, sn in pairs(T.snap) do
    local m = ctl.members[id]
    if m then
      local a = S.acc(m)
      local row = { id = id, slot = sn.slot, group = sn.group, kind = m.kind or sn.kind }
      for _, k in ipairs(S.FIELDS) do
        row[k] = math.max(0, (a[k] or 0) - ((sn.a or {})[k] or 0))
        r.tot[k] = r.tot[k] + row[k]
      end
      row.points = S.points(row)
      r.tot.points = r.tot.points + row.points
      r.rows[#r.rows + 1] = row
    end
  end
  table.sort(r.rows, function(a, b)
    if a.points ~= b.points then return a.points > b.points end
    return a.id < b.id
  end)
  if r.dur < 20 and r.tot.mined == 0 and r.tot.fed == 0 then return nil end
  S.reports[#S.reports + 1] = r
  while #S.reports > S.MAX do table.remove(S.reports, 1) end
  S.unseen = S.unseen + 1
  S.save()
  ctl.log(("Sefer raporu: %s - %s, %s, %s blok, %s cevher, %s puan"):format(e.name, r.why, U.dur(r.dur),
    U.num(r.tot.mined), U.num(r.tot.ores), U.num(r.tot.points)))
  if ctl.onReport then pcall(ctl.onReport, r) end
  return r
end

-- Unvanlar: { {title=, row=}, ... }
function S.titles(r)
  local t = {}
  local function best(field, title)
    local b
    for _, row in ipairs(r.rows) do
      if (row[field] or 0) > 0 and (not b or row[field] > b[field]) then b = row end
    end
    if b then t[#t + 1] = { title = title, row = b } end
  end
  if r.rows[1] and r.rows[1].points > 0 then t[#t + 1] = { title = "MVP", row = r.rows[1] } end
  best("ores", "Cevher avcisi")
  best("fed", "Yakitci")
  best("dist", "Gezgin")
  return t
end

-- Tum zamanlar: turtle'larin birikimli sayaclari
function S.allTime(ctl)
  local rows = {}
  for id, m in pairs(ctl.members) do
    if m.acc then
      local row = { id = id, slot = m.slot, group = m.unit, kind = m.kind }
      for _, k in ipairs(S.FIELDS) do row[k] = m.acc[k] or 0 end
      row.points = S.points(row)
      rows[#rows + 1] = row
    end
  end
  table.sort(rows, function(a, b)
    if a.points ~= b.points then return a.points > b.points end
    return a.id < b.id
  end)
  return rows
end

function S.save()
  if not fs then return end
  -- gecici dosyaya yaz, basariliysa yerine koy (disk doluysa eski dosya bozulmaz)
  local tmp = S.FILE .. ".tmp"
  local ok = pcall(function()
    local text = textutils.serialize({ reports = S.reports, unseen = S.unseen })
    local f = fs.open(tmp, "w")
    if not f then error("acilamadi", 0) end
    local wok, werr = pcall(f.write, text)
    f.close()
    if not wok then error(werr, 0) end
    if fs.exists(S.FILE) then fs.delete(S.FILE) end
    fs.move(tmp, S.FILE)
  end)
  if not ok then pcall(fs.delete, tmp) end
end

function S.load()
  if not (fs and fs.exists(S.FILE)) then return end
  local f = fs.open(S.FILE, "r")
  local d = textutils.unserialize(f.readAll())
  f.close()
  if type(d) == "table" then
    S.reports = type(d.reports) == "table" and d.reports or {}
    S.unseen = tonumber(d.unseen) or 0
  end
end

return S
