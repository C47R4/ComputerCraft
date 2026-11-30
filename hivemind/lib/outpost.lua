-- Karakol (outpost) geometrisi.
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

return O
