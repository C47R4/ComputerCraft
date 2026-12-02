-- Karakol (outpost) geometrisi.
--
-- Iki tur karakol vardir:
--   * Basit karakol (kontrolcuden "outpost add"): tek nokta = dock; alti bosaltma, ustu yakit sandigi.
--   * Sunuculu karakol (karakolda station.lua calisan bilgisayar): sunucu kendi noktalarini
--     (yakit / bosaltma) bildirir; turtle'lar ayni anda farkli noktalarda hizmet alabilir.
--     Sunucu bosaltma sandiklarindaki yakiti yakit sandiklarina, geri kalan her seyi genel depoya tasir.
--
-- Noktalar seride bitisik olmalidir (seridin sol yani, alti veya ustu; sag taraf park sirasidir).
-- Dock'un kendisi de nokta olabilir.
--
-- Karakol = koordinatla verilen bir yanasma hucresi (dock, D). Kurulum:
--   D'nin ALTINA bir sandik  -> turtle'lar malzemeyi buraya birakir
--   D'nin USTUNE bir sandik  -> yakit (komur) buraya konur, turtle'lar buradan alir
--   D hucresi bos (hava) olmali.
--
-- D'den "dir" yonune dogru bir serit (lane) ve seridin sag yaninda park yerleri uzanir:
--
--        dir ->
--   [D] [L1] [L2] [L3] ...      serit: sadece hizmete giden/donen turtle kullanir
--        [P1] [P2] [P3] ...     park yerleri (seridin sag tarafi)
--
-- Turtle'lar park yerlerinde bekler; sirayla P_k -> L_k -> ... -> L1 -> D gidip hizmet alir,
-- ayni yoldan geri doner. Miner'lar serit ve park yerlerini gerekirse kendileri kazar.
local U = require("lib.util")

local O = {}

O.PER_UNIT = 10   -- her birime ayrilan park yeri sayisi

local function vec(o)
  local h = U.DIRS[o.dir or 0]
  return h.x, h.z, -h.z, h.x   -- ileri, sag
end

-- Serit hucresi k (k=0 dock)
function O.lane(o, k)
  local hx, hz = vec(o)
  return { x = o.pos.x + hx * k, y = o.pos.y, z = o.pos.z + hz * k }
end

-- Park yeri k (k>=1)
function O.park(o, k)
  local hx, hz, rx, rz = vec(o)
  return { x = o.pos.x + hx * k + rx, y = o.pos.y, z = o.pos.z + hz * k + rz }
end

-- Park k -> dock yolu (baslangic haric)
function O.pathToDock(o, k)
  local p = {}
  for i = k, 0, -1 do p[#p + 1] = O.lane(o, i) end
  return p
end

-- Dock -> park k yolu
function O.pathFromDock(o, k)
  local p = {}
  for i = 1, k do p[#p + 1] = O.lane(o, i) end
  p[#p + 1] = O.park(o, k)
  return p
end

-- Karakolun noktalari (sunucusuz karakol icin tek birlesik nokta: dock)
function O.points(o)
  if o.points and #o.points > 0 then return o.points end
  return { { id = 1, type = "both", pos = o.pos, depositSide = "down", fuelSide = "up" } }
end

-- Bir noktanin bagli oldugu serit indeksi; gecersizse nil, sebep
function O.laneIndex(o, p)
  local hx, hz, rx, rz = vec(o)
  local dx, dy, dz = p.x - o.pos.x, p.y - o.pos.y, p.z - o.pos.z
  local j = dx * hx + dz * hz
  local lat = dx * rx + dz * rz
  if j < 0 then return nil, "nokta dock'un arkasinda kaliyor" end
  if lat == 0 and dy == 0 then
    if j == 0 then return 0 end
    return nil, "nokta seridin icinde olamaz (dock haric)"
  end
  if math.abs(lat) + math.abs(dy) ~= 1 then return nil, "nokta seride bitisik olmali (sol, ust veya alt)" end
  if lat == 1 then return nil, "seridin sag tarafi park sirasi; noktayi sol tarafa koyun" end
  if j == 0 then return nil, "dock'a bitisik nokta olamaz; en az 1 blok ileri koyun" end
  return j
end

---------------------------------------------------------------- zemin
-- Sunuculu karakolda dock'un altindaki blok katmani (y = dock.y - 1) zemindir: turtle'lar bu
-- katmana sadece dock'un x,z sutunundan (delik) girer, katmanin baska hicbir blogunu kazmaz.
-- Karakola alttan gelen her turtle bu sutundan dock'a cikar, giderken ayni sutundan iner.
--
--   y        dock + serit + park sirasi
--   y-1      ZEMIN (sadece dock sutunu delik)
--   y-2      sutun
--   y-3      galeri: seridin altinda, dock sutunundan seridin sonuna; yaninda (k. park yerinin
--            altinda) her turtle'in cebi. Karakoldan inen turtle cebinde bekler.
--   y-2-k    k. turtle'in karakola gelirken kullandigi kat (yollar kesismez), cebinin altindan cikar

-- Zemin bolgesi: { y, x, z (delik), r (yatay yaricap) } ya da nil (sunucusuz / kapali)
function O.floorZone(o, nUnits)
  if not (o and o.server and o.pos) or o.floor == false then return nil end
  local maxJ = 0
  for _, p in ipairs(o.points or {}) do
    local j = p.pos and O.laneIndex(o, p.pos)
    if j and j > maxJ then maxJ = j end
  end
  local ext = O.PER_UNIT * math.max(1, nUnits or 1) + maxJ + 8
  return { y = o.pos.y - 1, x = o.pos.x, z = o.pos.z, r = math.max(32, ext) }
end

-- Hucre zemin bolgesinde mi (delik haric)?
function O.inFloor(f, x, y, z)
  return f ~= nil and y == f.y and x ~= nil and math.abs(x - f.x) <= f.r and math.abs(z - f.z) <= f.r
    and not (x == f.x and z == f.z)
end

function O.galleryY(o) return o.pos.y - 3 end
function O.layerY(o, k) return o.pos.y - 2 - k end

-- Seridin j. hucresinin / k. park yerinin altinda, y yuksekliginde
function O.under(o, j, y) local p = O.lane(o, j); p.y = y; return p end
function O.pocket(o, k, y) local p = O.park(o, k); p.y = y; return p end

-- Dock sutunu: y1'den y2'ye (ikisi dahil, sirayla)
function O.column(o, y1, y2)
  local p, s = {}, (y2 >= y1) and 1 or -1
  for y = y1, y2, s do p[#p + 1] = { x = o.pos.x, y = y, z = o.pos.z } end
  return p
end

-- Seridin altinda j1'den j2'ye (ikisi dahil)
function O.underRun(o, j1, j2, y)
  local p, s = {}, (j2 >= j1) and 1 or -1
  for j = j1, j2, s do p[#p + 1] = O.under(o, j, y) end
  return p
end

-- Bir konum karakolda nerede: "dock" | "lane", j | "park", k | nil
function O.locate(o, p)
  if not (p and o.pos) or p.y ~= o.pos.y then return nil end
  local h = U.DIRS[o.dir or 0]
  local hx, hz, rx, rz = h.x, h.z, -h.z, h.x
  local dx, dz = p.x - o.pos.x, p.z - o.pos.z
  local j, lat = dx * hx + dz * hz, dx * rx + dz * rz
  if j == 0 and lat == 0 then return "dock", 0 end
  if j >= 1 and lat == 0 then return "lane", j end
  if j >= 1 and lat == 1 then return "park", j end
  return nil
end

-- Seritte bir yerden digerine yol (baslangic haric).
-- from/to: { pos=, j= } ; pos serit hucresi degilse once/sonra seride girilir
function O.route(o, from, to)
  local p = {}
  local fromLane = U.eq(from.pos, O.lane(o, from.j))
  if not fromLane then p[#p + 1] = O.lane(o, from.j) end
  local step = (to.j >= from.j) and 1 or -1
  for j = from.j + step, to.j, step do p[#p + 1] = O.lane(o, j) end
  if from.j == to.j and fromLane and U.eq(from.pos, to.pos) then return p end
  if not U.eq(to.pos, O.lane(o, to.j)) then p[#p + 1] = to.pos end
  return p
end

return O
