-- Karakol (outpost) geometrisi: cizgiler.
--
-- Karakol tek bir dock yerine CIZGILERDEN olusur. Her cizginin bir baslangic blogu, bir yonu
-- (north/east/south/west) ve bir uzunlugu (max uzunluk) vardir; baslangictan o yone uzanir.
-- Ayni turden birden fazla cizgi olabilir.
--
--   yol     (road)    : turtle'larin yurudugu hucreler. Her yere konabilir; yol cizgileri
--                       birbirine bitisik/kesisik oldukca tek bir yol agi olusturur.
--   park    (park)    : turtle'larin bekledigi yerler. Bir yol hucresine bitisik her hucresi
--                       bir park yeridir.
--   servis  (service) : yakit / bosaltma noktalarinin bulundugu hucreler. Turtle yoldan
--                       noktaya girer, ustundeki/altindaki sandiktan hizmet alir, yola doner.
--
-- Park ve servis cizgileri bir yol cizgisine BITISIK olmalidir (en az bir hucresi bir yol
-- hucresine yandan, ustten ya da alttan degmeli). Sadece yola bitisik hucreler kullanilir:
-- bir park cizgisini yola paralel koyarsaniz her hucresi bir park yeri olur.
--
--   üstten (ornek)
--        [Y][B][ ][ ]          servis cizgisi (B: bosaltma, Y: yakit noktasi)
--   [G][=][=][=][=][=][=]      yol cizgisi (G: giris = giris yolunun baslangici)
--        [P][P][P][P][P]       park cizgisi
--
-- GIRIS: giris olarak secilen yol cizgisinin baslangic blogu (varsayilan: ilk yol cizgisi).
-- Eski dock'un yerini alir: karakola gelen turtle'lar giristen yol agina cikar, giderken
-- giristen iner. Zeminli karakolda zemindeki tek delik girisin altidir; yeraltindaki galeri
-- ve cepler giris yolunun yonunde uzanir (asagida "zemin").
--
-- Sunucusuz (eski, basit) karakol dock + yon ile tanimlanir; burada otomatik olarak cizgilere
-- cevrilir: dock'tan yone uzanan bir yol, sag yaninda bir park cizgisi, dock'un kendisi
-- (alti bosaltma, ustu yakit sandigi) tek hizmet noktasi.
local U = require("lib.util")

local O = {}

O.PER_UNIT = 10   -- bir birimin en fazla turtle sayisi (zemin/galeri boyutu icin)
O.MAXLEN = 64     -- bir cizginin en fazla uzunlugu
O.KINDS = { road = "yol", park = "park", service = "servis" }
O.KIND_PARSE = {
  road = "road", yol = "road", r = "road",
  park = "park", p = "park",
  service = "service", servis = "service", s = "service",
}

local N6 = {
  { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, 1, 0 }, { 0, -1, 0 },
}

local function vec(dir)
  local h = U.DIRS[dir or 0]
  return h.x, h.z, -h.z, h.x   -- ileri, sag
end

---------------------------------------------------------------- cizgi
-- Cizginin i. hucresi (i=0 baslangic)
function O.lineCell(l, i)
  local hx, hz = vec(l.dir)
  return { x = l.pos.x + hx * i, y = l.pos.y, z = l.pos.z + hz * i }
end

function O.cells(l)
  local r = {}
  for i = 0, math.max(1, l.len or 1) - 1 do r[#r + 1] = O.lineCell(l, i) end
  return r
end

function O.lineText(l)
  return ("#%d %-6s %s %s x%d"):format(l.id or 0, O.KINDS[l.kind] or tostring(l.kind), U.key(l.pos), U.dirName(l.dir), l.len or 1)
end

---------------------------------------------------------------- eski karakol -> cizgiler
-- Sunucusuz / eski karakol: dock (o.pos) + yon. need: gereken park yeri sayisi.
local function legacyLines(o, need)
  local hx, hz, rx, rz = vec(o.dir)
  local maxJ = 0
  for _, p in ipairs(o.points or {}) do
    if p.pos then
      local dx, dz = p.pos.x - o.pos.x, p.pos.z - o.pos.z
      local j = dx * hx + dz * hz
      if j > maxJ then maxJ = j end
    end
  end
  need = math.max(1, need or O.PER_UNIT)
  return {
    { id = 1, kind = "road", pos = U.copyPos(o.pos), dir = o.dir or 0, len = math.max(need, maxJ) + 1 },
    { id = 2, kind = "park", pos = { x = o.pos.x + hx + rx, y = o.pos.y, z = o.pos.z + hz + rz }, dir = o.dir or 0, len = need },
  }
end

-- Karakolun noktalari (sunucusuz karakol icin tek birlesik nokta: dock)
function O.points(o)
  if o.points and #o.points > 0 then return o.points end
  if o.lines and #o.lines > 0 then return {} end
  return { { id = 1, type = "both", pos = o.pos, depositSide = "down", fuelSide = "up" } }
end

-- Karakolun cizgileri (eski karakol icin uretilir)
function O.lines(o, need)
  if o.lines and #o.lines > 0 then return o.lines end
  if not o.pos then return {} end
  return legacyLines(o, need)
end

-- Giris cizgisi
function O.entryLine(lines, entryId)
  local first
  for _, l in ipairs(lines) do
    if l.kind == "road" then
      if entryId and l.id == entryId then return l end
      if not first or (l.id or 0) < (first.id or 0) then first = l end
    end
  end
  return first
end

---------------------------------------------------------------- dogrulama
-- Cizgi listesini dogrula. opts.floorY: zemin katmani (bu y ve alti cizgi olamaz).
-- Donus: true | false, sebep
function O.check(lines, opts)
  opts = opts or {}
  local owner, road = {}, {}
  for _, l in ipairs(lines) do
    if not O.KINDS[l.kind] then return false, "cizgi turu: road | park | service" end
    if not (l.pos and l.pos.x and l.pos.y and l.pos.z) then return false, "cizgi #" .. tostring(l.id) .. ": koordinat yok" end
    if not U.DIRS[l.dir or -1] then return false, "cizgi #" .. tostring(l.id) .. ": yon gecersiz" end
    if not l.len or l.len < 1 or l.len > O.MAXLEN then
      return false, ("cizgi #%s: uzunluk 1..%d olmali"):format(tostring(l.id), O.MAXLEN)
    end
    for _, c in ipairs(O.cells(l)) do
      local k = U.key(c)
      if owner[k] then
        return false, ("cizgi #%s cizgi #%s ile %s hucresinde cakisiyor"):format(tostring(l.id), tostring(owner[k].id), k)
      end
      if opts.floorY and c.y <= opts.floorY then
        return false, ("cizgi #%s zemin katinda/altinda (y<=%d); girisin katina ya da ustune koyun"):format(tostring(l.id), opts.floorY)
      end
      owner[k] = l
      if l.kind == "road" then road[k] = true end
    end
  end
  for _, l in ipairs(lines) do
    if l.kind ~= "road" then
      local ok = false
      for _, c in ipairs(O.cells(l)) do
        for _, d in ipairs(N6) do
          if road[U.key(c.x + d[1], c.y + d[2], c.z + d[3])] then ok = true; break end
        end
        if ok then break end
      end
      if not ok then return false, ("%s cizgisi #%s hicbir yol cizgisine bitisik degil"):format(O.KINDS[l.kind], tostring(l.id)) end
    end
  end
  return true
end

---------------------------------------------------------------- yerlesim
-- Karakolun cozulmus yerlesimi:
--   entry  : { pos, dir, id }        giris (eski dock)
--   road   : key -> true             yol hucreleri
--   reach  : key -> true             giristen yol agiyla ulasilabilen yol hucreleri
--   owner  : key -> cizgi
--   slots  : { {pos, dir, line, i} } park yerleri (sirali: cizgi no, hucre)
--   points : { {p, pos} }            kullanilabilir hizmet noktalari
--   bad    : { metin }               kullanilamayan nokta/cizgi uyarilari
--   cells  : { {pos, kind} }         cizim icin tum hucreler
function O.layout(o, need)
  local lines = O.lines(o, need)
  local L = { road = {}, reach = {}, owner = {}, slots = {}, points = {}, bad = {}, cells = {}, lines = lines }
  local e = O.entryLine(lines, o.entry)
  if not e then
    L.bad[#L.bad + 1] = "yol cizgisi yok"
    return L
  end
  L.entry = { pos = U.copyPos(e.pos), dir = e.dir or 0, id = e.id }
  for _, l in ipairs(lines) do
    for _, c in ipairs(O.cells(l)) do
      local k = U.key(c)
      if not L.owner[k] then
        L.owner[k] = l
        L.cells[#L.cells + 1] = { pos = c, kind = l.kind }
        if l.kind == "road" then L.road[k] = true end
      end
    end
  end
  -- giristen yol agi
  local q, h = { e.pos }, 1
  L.reach[U.key(e.pos)] = true
  while h <= #q do
    local c = q[h]; h = h + 1
    for _, d in ipairs(N6) do
      local n = { x = c.x + d[1], y = c.y + d[2], z = c.z + d[3] }
      local k = U.key(n)
      if L.road[k] and not L.reach[k] then L.reach[k] = true; q[#q + 1] = n end
    end
  end
  local function attached(c)
    for _, d in ipairs(N6) do
      if L.reach[U.key(c.x + d[1], c.y + d[2], c.z + d[3])] then return true end
    end
    return false
  end
  for _, l in ipairs(lines) do
    if l.kind == "road" then
      if not L.reach[U.key(l.pos)] then L.bad[#L.bad + 1] = "yol cizgisi #" .. tostring(l.id) .. " girise bagli degil" end
    end
  end
  -- park yerleri: cizgi no sirasiyla, yola bitisik hucreler
  local parks = {}
  for _, l in ipairs(lines) do if l.kind == "park" then parks[#parks + 1] = l end end
  table.sort(parks, function(a, b) return (a.id or 0) < (b.id or 0) end)
  for _, l in ipairs(parks) do
    local n = 0
    for i, c in ipairs(O.cells(l)) do
      if attached(c) then
        n = n + 1
        L.slots[#L.slots + 1] = { pos = c, dir = l.dir or 0, line = l.id, i = i - 1 }
      end
    end
    if n == 0 then L.bad[#L.bad + 1] = "park cizgisi #" .. tostring(l.id) .. " girise bagli bir yola bitisik degil" end
  end
  -- hizmet noktalari: yol hucresi ya da yola bitisik hucre
  for _, p in ipairs(O.points(o)) do
    if p.pos and (L.reach[U.key(p.pos)] or attached(p.pos)) then
      L.points[#L.points + 1] = { p = p, pos = p.pos }
    else
      L.bad[#L.bad + 1] = "nokta #" .. tostring(p.id) .. " " .. (p.pos and U.key(p.pos) or "?") .. " yola bagli degil"
    end
  end
  return L
end

-- Noktanin bir servis cizgisi hucresinde olup olmadigi (sunucu dogrulamasi icin)
function O.serviceCellOf(lines, pos)
  for _, l in ipairs(lines) do
    if l.kind == "service" then
      for i, c in ipairs(O.cells(l)) do
        if U.eq(c, pos) then return l, i - 1 end
      end
    end
  end
  return nil
end

-- Hucre karakolun bir cizgisinde ya da hizmet noktasinda mi (yuzeyde bilinen yer)?
function O.known(L, p)
  if not p then return false end
  local k = U.key(p)
  if L.owner[k] then return true end
  for _, pt in ipairs(L.points) do if U.eq(pt.pos, p) then return true end end
  return false
end

-- Yol agi uzerinden from'dan to'ya yol (baslangic haric, hedef dahil).
-- from/to: yol hucresi ya da yola bitisik bir hucre (park yeri, nokta). Yol yoksa nil.
function O.path(L, from, to)
  if not (from and to) then return nil end
  if U.eq(from, to) then return {} end
  local fk = U.key(from)
  local fromRoad = L.reach[fk]
  local starts = {}
  if fromRoad then starts[1] = from
  else
    for _, d in ipairs(N6) do
      local n = { x = from.x + d[1], y = from.y + d[2], z = from.z + d[3] }
      if L.reach[U.key(n)] then starts[#starts + 1] = n end
    end
  end
  local goal = {}
  if L.reach[U.key(to)] then goal[U.key(to)] = true
  else
    for _, d in ipairs(N6) do
      local k = U.key(to.x + d[1], to.y + d[2], to.z + d[3])
      if L.reach[k] then goal[k] = true end
    end
  end
  if #starts == 0 or not next(goal) then return nil end
  -- dogrudan komsu (yoldan yola degil): from yol degilse ve to from'a bitisik bir yolsa vs. BFS halleder
  local prev, q, h = {}, {}, 1
  for _, s in ipairs(starts) do
    local k = U.key(s)
    if prev[k] == nil then prev[k] = false; q[#q + 1] = s end
  end
  local found
  while h <= #q do
    local c = q[h]; h = h + 1
    local ck = U.key(c)
    if goal[ck] then found = c; break end
    for _, d in ipairs(N6) do
      local n = { x = c.x + d[1], y = c.y + d[2], z = c.z + d[3] }
      local k = U.key(n)
      if L.reach[k] and prev[k] == nil then prev[k] = c; q[#q + 1] = n end
    end
  end
  if not found then return nil end
  local rev, c = {}, found
  while c do
    rev[#rev + 1] = c
    c = prev[U.key(c)] or nil
  end
  local p = {}
  for i = #rev, 1, -1 do
    if not (fromRoad and i == #rev) then p[#p + 1] = rev[i] end
  end
  if not L.reach[U.key(to)] then p[#p + 1] = { x = to.x, y = to.y, z = to.z } end
  return p
end

-- Yol aginda giristen en uzak hucre (zeminsiz karakola ilk varis noktasi)
function O.farRoad(L)
  if not L.entry then return nil end
  local dist, q, h = { [U.key(L.entry.pos)] = 0 }, { L.entry.pos }, 1
  local best, bd = L.entry.pos, 0
  while h <= #q do
    local c = q[h]; h = h + 1
    local cd = dist[U.key(c)]
    if cd > bd then best, bd = c, cd end
    for _, d in ipairs(N6) do
      local n = { x = c.x + d[1], y = c.y + d[2], z = c.z + d[3] }
      local k = U.key(n)
      if L.reach[k] and not dist[k] then dist[k] = cd + 1; q[#q + 1] = n end
    end
  end
  return best
end

-- Yol aginin tamamini (ve verilen ek hucreleri: park yerleri, noktalar) gezen yol;
-- giristen baslar, giriste biter (baslangic haric). Kazamayan loader'lar icin lider acar.
-- (derinlik oncelikli gezinti: her yol hucresinden en fazla iki kez gecer)
function O.tour(L, extra)
  if not L.entry then return {} end
  local ex = {}
  for _, c in ipairs(extra or {}) do if not L.reach[U.key(c)] then ex[U.key(c)] = true end end
  local seen, p = {}, {}
  local function visit(c)
    seen[U.key(c)] = true
    for _, d in ipairs(N6) do
      local n = { x = c.x + d[1], y = c.y + d[2], z = c.z + d[3] }
      local k = U.key(n)
      if ex[k] and not seen[k] then seen[k] = true; p[#p + 1] = n; p[#p + 1] = c end
    end
    for _, d in ipairs(N6) do
      local n = { x = c.x + d[1], y = c.y + d[2], z = c.z + d[3] }
      local k = U.key(n)
      if L.reach[k] and not seen[k] then p[#p + 1] = n; visit(n); p[#p + 1] = c end
    end
  end
  visit(L.entry.pos)
  return p
end

---------------------------------------------------------------- zemin
-- Sunuculu karakolda girisin altindaki blok katmani (y = giris.y - 1) zemindir: turtle'lar bu
-- katmana sadece girisin x,z sutunundan (delik) girer, katmanin baska hicbir blogunu kazmaz.
-- Karakola alttan gelen her turtle bu sutundan girise cikar, giderken ayni sutundan iner.
-- (o.pos / o.dir = giris; asagidaki yeraltı geometrisi giris yolunun yonune gore)
--
--   y        cizgiler (yol, park, servis)
--   y-1      ZEMIN (sadece giris sutunu delik)
--   y-2      sutun
--   y-3      galeri: giris yolunun yonunde, giris sutunundan disa; yaninda (sag tarafta)
--            her turtle'in cebi. Karakoldan inen turtle cebinde bekler.
--   y-2-k    k. turtle'in karakola gelirken kullandigi kat (yollar kesismez), cebinin altindan cikar

-- Cizgilerin giristen en uzak yatay mesafesi
local function extent(o)
  local e = 0
  for _, l in ipairs(o.lines or {}) do
    for _, c in ipairs(O.cells(l)) do
      e = math.max(e, math.abs(c.x - o.pos.x), math.abs(c.z - o.pos.z))
    end
  end
  for _, p in ipairs(o.points or {}) do
    if p.pos then e = math.max(e, math.abs(p.pos.x - o.pos.x), math.abs(p.pos.z - o.pos.z)) end
  end
  return e
end

-- Zemin bolgesi: { y, x, z (delik), r (yatay yaricap) } ya da nil (sunucusuz / kapali)
function O.floorZone(o, nUnits)
  if not (o and o.server and o.pos) or o.floor == false then return nil end
  local ext = math.max(O.PER_UNIT * math.max(1, nUnits or 1) + 8, extent(o) + 8)
  return { y = o.pos.y - 1, x = o.pos.x, z = o.pos.z, r = math.max(32, ext) }
end

-- Hucre zemin bolgesinde mi (delik haric)?
function O.inFloor(f, x, y, z)
  return f ~= nil and y == f.y and x ~= nil and math.abs(x - f.x) <= f.r and math.abs(z - f.z) <= f.r
    and not (x == f.x and z == f.z)
end

function O.galleryY(o) return o.pos.y - 3 end
function O.layerY(o, k) return o.pos.y - 2 - k end

-- Giris yolu ekseninde j. hucre (j=0 giris), giris yuksekliginde
function O.lane(o, k)
  local hx, hz = vec(o.dir)
  return { x = o.pos.x + hx * k, y = o.pos.y, z = o.pos.z + hz * k }
end

-- Giris ekseninin j. hucresinin altinda / k. cebin (eksenin sag yani) y yuksekliginde
function O.under(o, j, y) local p = O.lane(o, j); p.y = y; return p end
function O.pocket(o, k, y)
  local hx, hz, rx, rz = vec(o.dir)
  return { x = o.pos.x + hx * k + rx, y = y, z = o.pos.z + hz * k + rz }
end

-- Giris sutunu: y1'den y2'ye (ikisi dahil, sirayla)
function O.column(o, y1, y2)
  local p, s = {}, (y2 >= y1) and 1 or -1
  for y = y1, y2, s do p[#p + 1] = { x = o.pos.x, y = y, z = o.pos.z } end
  return p
end

-- Giris ekseninin altinda j1'den j2'ye (ikisi dahil)
function O.underRun(o, j1, j2, y)
  local p, s = {}, (j2 >= j1) and 1 or -1
  for j = j1, j2, s do p[#p + 1] = O.under(o, j, y) end
  return p
end

return O
