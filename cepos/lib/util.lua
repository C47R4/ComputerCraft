-- CepOS: ortak yardimcilar (ekrandan bagimsiz). Her modulde `U` olarak hazir.
local U = {}

local atan2 = math.atan2 or math.atan

function U.now() return os.epoch("utc") / 1000 end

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

function U.fit(s, w)
  s = tostring(s or "")
  if w < 1 then return "" end
  if #s > w then return s:sub(1, w) end
  return s
end

function U.padr(s, w) s = U.fit(s, w); return s .. string.rep(" ", w - #s) end

function U.center(s, w)
  s = U.fit(s, w)
  local p = math.floor((w - #s) / 2)
  return U.padr(string.rep(" ", p) .. s, w)
end

function U.wrap(s, w)
  local lines, cur = {}, ""
  for word in tostring(s or ""):gmatch("%S+") do
    while #word > w do
      if cur ~= "" then lines[#lines + 1] = cur; cur = "" end
      lines[#lines + 1] = word:sub(1, w)
      word = word:sub(w + 1)
    end
    if cur == "" then cur = word
    elseif #cur + 1 + #word <= w then cur = cur .. " " .. word
    else lines[#lines + 1] = cur; cur = word end
  end
  if cur ~= "" then lines[#lines + 1] = cur end
  return lines
end

function U.key(p) return p and (p.x .. "," .. p.y .. "," .. p.z) or "?" end
function U.short(n) return (tostring(n or "?"):gsub("^minecraft:", "")) end

function U.readTable(path)
  if not fs.exists(path) then return nil end
  local f = fs.open(path, "r")
  if not f then return nil end
  local d = textutils.unserialize(f.readAll() or "")
  f.close()
  return type(d) == "table" and d or nil
end

-- Donus: basarili mi (disk doluysa false)
function U.writeTable(path, t)
  return (pcall(function()
    local f = fs.open(path, "w")
    if not f then error("acilamadi") end
    f.write(textutils.serialize(t))
    f.close()
  end))
end

---------------------------------------------------------------- yonler
U.SECTOR = { "kuzey", "kuzeydogu", "dogu", "guneydogu", "guney", "guneybati", "bati", "kuzeybati" }
U.SECTOR_S = { "K", "KD", "D", "GD", "G", "GB", "B", "KB" }
U.REL = { "ILERI", "SAG ON", "SAG", "SAG ARKA", "GERI", "SOL ARKA", "SOL", "SOL ON" }

-- Kuzeyden saat yonunde aci (derece). Kuzey = -z, dogu = +x.
function U.angleOf(dx, dz) return math.deg(atan2(dx, -dz)) % 360 end
function U.sectorOf(ang) return math.floor((ang % 360 + 22.5) / 45) % 8 end

-- a'dan b'ye yol bilgisi: yatay mesafe, aci, dikey fark
function U.route(a, b)
  if not (a and b) then return nil end
  local dx, dz, dy = b.x - a.x, b.z - a.z, b.y - a.y
  return { dx = dx, dz = dz, dy = dy, dist = math.floor(math.sqrt(dx * dx + dz * dz) + 0.5),
    ang = U.angleOf(dx, dz) }
end

function U.vertText(dy, long)
  if dy == 0 then return long and "ayni seviyede" or "" end
  return math.abs(dy) .. (long and " blok " or " ") .. (dy > 0 and "yukari" or "asagi")
end

-- "45 blok KD, 8 asagi"
function U.routeShort(r)
  if not r then return nil end
  if r.dist <= 1 then
    return r.dy == 0 and "burada" or ("burada, " .. U.vertText(r.dy))
  end
  local s = r.dist .. " blok " .. U.SECTOR_S[U.sectorOf(r.ang) + 1]
  if r.dy ~= 0 then s = s .. ", " .. U.vertText(r.dy) end
  return s
end

return U
