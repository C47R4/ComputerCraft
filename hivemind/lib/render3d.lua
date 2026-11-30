-- Basit ASCII 3B goruntuleyici (voxel raycaster).
--
-- Scratch'teki "2D motorda 3D" raycaster'larin mantigi: ekrandaki her karakter icin
-- kameradan bir isin atilir ve kontrolcunun 3B haritasinda blok blok ilerlenir (3D DDA).
-- Isin ilk dolu bloga carpinca:
--   karakter = uzakliga gore  @ % # * + = - : .   (yakin -> uzak)
--   renk     = blok turune gore (listedeki bloklar kendi rengiyle, tas yuzeye gore golgeli)
-- Bilinmeyen hucreler ve hava saydamdir; boylece sadece turtle'larin gordugu yuzeyler cizilir.
-- XRAY modunda sadece focus/good bloklar ve turtle'lar gorunur (damarlari gormek icin).
--
-- Iki kamera modu:
--   orbit : Blender'da bir objeye odaklanmak gibi. Kamera bir hedef noktanin (varsayilan:
--           haritanin merkezi) etrafinda kure yuzeyinde doner, yakinlasir/uzaklasir.
--   fly   : birinci sahis; kamera haritanin icinde yurur.
-- Isinlar haritanin sinir kutusuna kirpilir, bos uzayda bosuna ilerlenmez.
local U = require("lib.util")
local Map = require("lib.map")
local Blocks = require("lib.blocks")

local R = {}

-- Orbit baslangic uzakligi = harita yaricapi x FIT. Dikey gorus acisi (~28 derece yari aci)
-- yaricapin ~2.1 katini gerektirir; 2.3 ile haritanin tamami kenar payiyla ekrana sigar.
R.FIT = 2.3

local floor, abs, sqrt, sin, cos, tan, huge = math.floor, math.abs, math.sqrt, math.sin, math.cos, math.tan, math.huge
local RAMP = "@%#*+=-:."
local NR = #RAMP

local function hex(c) return string.format("%x", math.floor(math.log(c) / math.log(2) + 0.5)) end

---------------------------------------------------------------- kamera
local function baseCam()
  return { yaw = 0, pitch = -0.1, fov = math.rad(75), maxDist = 32, xray = false, res = 1, mode = "fly" }
end

function R.newCamera(pos, heading)
  local cam = baseCam()
  cam.x, cam.y, cam.z = pos.x + 0.5, pos.y + 0.5, pos.z + 0.5
  cam.yaw = (heading or 0) * math.pi / 2   -- 0 = kuzey (-z), pi/2 = dogu (+x)
  return cam
end

-- Bir pozisyonun biraz arkasinda baslayan birinci sahis kamera
function R.cameraBehind(pos, heading, back)
  local cam = R.newCamera(pos, heading)
  back = back or 4
  cam.x = cam.x - sin(cam.yaw) * back
  cam.z = cam.z + cos(cam.yaw) * back
  return cam
end

-- Haritanin merkezi ve yaricapi (sinir kutusundan)
function R.mapCenter()
  local b = Map.bounds
  if not b then return nil end
  local c = { x = (b.x1 + b.x2 + 1) / 2, y = (b.y1 + b.y2 + 1) / 2, z = (b.z1 + b.z2 + 1) / 2 }
  local r = sqrt((b.x2 - b.x1 + 1) ^ 2 + (b.y2 - b.y1 + 1) ^ 2 + (b.z2 - b.z1 + 1) ^ 2) / 2
  return c, math.max(4, r)
end

-- Orbit kamera: target etrafinda, dist uzakliginda
function R.newOrbit(target, radius, heading)
  local cam = baseCam()
  cam.mode = "orbit"
  cam.target = { x = target.x, y = target.y, z = target.z }
  cam.radius = radius or 16
  cam.dist = math.max(8, cam.radius * R.FIT)
  cam.yaw = (heading or 0) * math.pi / 2 + math.pi / 6
  cam.pitch = -0.6
  R.updateOrbit(cam)
  return cam
end

-- Haritanin tam ortasina odaklan
function R.focusMap(cam)
  local c, r = R.mapCenter()
  if not c then return false end
  cam.mode = "orbit"
  cam.target, cam.radius = c, r
  cam.dist = math.max(8, r * R.FIT)
  R.updateOrbit(cam)
  return true
end

-- Bir noktaya odaklan (ornegin lider)
function R.focusPoint(cam, p, radius)
  cam.mode = "orbit"
  cam.target = { x = p.x + 0.5, y = p.y + 0.5, z = p.z + 0.5 }
  cam.radius = radius or 12
  cam.dist = math.max(8, cam.radius * 1.5)
  R.updateOrbit(cam)
end

function R.basis(cam)
  local cy, sy, cp, sp = cos(cam.yaw), sin(cam.yaw), cos(cam.pitch), sin(cam.pitch)
  local fx, fy, fz = sy * cp, sp, -cy * cp
  local rx, ry, rz = cy, 0, sy
  local ux = ry * fz - rz * fy
  local uy = rz * fx - rx * fz
  local uz = rx * fy - ry * fx
  return fx, fy, fz, rx, ry, rz, ux, uy, uz
end

function R.updateOrbit(cam)
  if cam.mode ~= "orbit" then return end
  local fx, fy, fz = R.basis(cam)
  cam.x = cam.target.x - fx * cam.dist
  cam.y = cam.target.y - fy * cam.dist
  cam.z = cam.target.z - fz * cam.dist
end

-- Orbit: hedef etrafinda don (kure yuzeyinde)
function R.orbit(cam, dyaw, dpitch)
  cam.yaw = (cam.yaw + (dyaw or 0)) % (2 * math.pi)
  cam.pitch = U.clamp(cam.pitch + (dpitch or 0), -1.5, 1.5)
  R.updateOrbit(cam)
end

-- Orbit: yakinlas (<1) / uzaklas (>1)
function R.zoom(cam, factor)
  cam.dist = U.clamp(cam.dist * factor, 2, 400)
  R.updateOrbit(cam)
end

-- Orbit: hedefi ekran duzleminde kaydir (dr: saga, du: yukari, blok)
function R.pan(cam, dr, du)
  local _, _, _, rx, ry, rz, ux, uy, uz = R.basis(cam)
  local t = cam.target
  t.x = t.x + rx * dr + ux * du
  t.y = t.y + ry * dr + uy * du
  t.z = t.z + rz * dr + uz * du
  R.updateOrbit(cam)
end

-- Fly: df ileri, dr saga, du yukari (yatay duzlemde, bakis yonune gore)
function R.move(cam, df, dr, du)
  local cy, sy = cos(cam.yaw), sin(cam.yaw)
  cam.x = cam.x + sy * df + cy * dr
  cam.z = cam.z - cy * df + sy * dr
  cam.y = cam.y + (du or 0)
end

function R.turn(cam, dyaw, dpitch)
  cam.yaw = (cam.yaw + (dyaw or 0)) % (2 * math.pi)
  cam.pitch = U.clamp(cam.pitch + (dpitch or 0), -1.4, 1.4)
end

-- Fly <-> orbit gecisi (gorunen bakis korunur)
function R.toggleMode(cam)
  if cam.mode == "orbit" then
    cam.mode = "fly"
  else
    local fx, fy, fz = R.basis(cam)
    cam.mode = "orbit"
    cam.dist = cam.dist or 16
    cam.radius = cam.radius or 16
    cam.target = { x = cam.x + fx * cam.dist, y = cam.y + fy * cam.dist, z = cam.z + fz * cam.dist }
    R.updateOrbit(cam)
  end
end

function R.headingName(cam)
  local d = floor(cam.yaw / (math.pi / 2) + 0.5) % 4
  return U.dirName(d)
end

---------------------------------------------------------------- turtle'lar
local function okey(x, y, z) return (x * 1024 + (y + 64)) * 67108864 + (z + 33554432) end

-- members -> numerik anahtarli {c=karakter, fg=renk}
function R.occupancy(members, slotChar)
  local occ = {}
  for _, m in pairs(members) do
    if m.pos then
      occ[okey(m.pos.x, m.pos.y, m.pos.z)] = {
        c = (m.slot and slotChar and slotChar[m.slot]) or "T",
        fg = U.online(m) and colors.yellow or colors.red,
        p = m.pos,
      }
    end
  end
  return occ
end

---------------------------------------------------------------- cizim
-- Isinin kutuya giris/cikis t degerleri (slab yontemi)
local function clipBox(ox, oy, oz, dx, dy, dz, b)
  local t0, t1 = 0, huge
  local o = { ox, oy, oz }
  local d = { dx, dy, dz }
  local lo = { b.x1, b.y1, b.z1 }
  local hi = { b.x2 + 1, b.y2 + 1, b.z2 + 1 }
  for a = 1, 3 do
    if abs(d[a]) < 1e-9 then
      if o[a] < lo[a] or o[a] > hi[a] then return nil end
    else
      local ta, tb = (lo[a] - o[a]) / d[a], (hi[a] - o[a]) / d[a]
      if ta > tb then ta, tb = tb, ta end
      if ta > t0 then t0 = ta end
      if tb < t1 then t1 = tb end
      if t0 > t1 then return nil end
    end
  end
  return t0, t1
end

-- Kareyi hesapla. Donus: { {text, fg, bg}, ... } (H satir, W karakter, blit formatinda)
function R.render(cam, W, H, occ, isColor)
  occ = occ or {}
  if cam.mode == "orbit" then R.updateOrbit(cam) end
  local res = cam.res or 1
  local RW, RH = math.max(1, floor(W / res)), math.max(1, floor(H / res))
  local fx, fy, fz, rx, ry, rz, ux, uy, uz = R.basis(cam)
  local tf = tan(cam.fov / 2)
  local aspect = (RH * 9) / (RW * 6)   -- CC karakteri ~6x9 piksel
  local xray = cam.xray
  local ox, oy, oz = cam.x, cam.y, cam.z
  local pal = Map.pal

  -- mesafe -> karakter araligi
  local nearT, farT
  if cam.mode == "orbit" then
    nearT = math.max(0, cam.dist - cam.radius)
    farT = cam.dist + cam.radius
  else
    nearT, farT = 0, xray and math.min(cam.maxDist, 28) or cam.maxDist
  end
  local span = math.max(1, farT - nearT)

  -- isinlar haritanin sinir kutusuna (+ turtle'lar) kirpilir
  local box = Map.bounds and U.copy(Map.bounds) or nil
  for _, o in pairs(occ) do
    local p = o.p
    if not box then box = { x1 = p.x, y1 = p.y, z1 = p.z, x2 = p.x, y2 = p.y, z2 = p.z }
    else
      box.x1, box.y1, box.z1 = math.min(box.x1, p.x), math.min(box.y1, p.y), math.min(box.z1, p.z)
      box.x2, box.y2, box.z2 = math.max(box.x2, p.x), math.max(box.y2, p.y), math.max(box.z2, p.z)
    end
  end

  local lastK, cells = nil, nil
  local styles = {}
  local function styleOf(id)
    local s = styles[id]
    if s ~= nil then return s end
    local name = pal[id]
    if not name or U.PASSABLE[name] then s = false
    else
      local e = Blocks.find(name)
      if e then s = { color = e.color, sym = e.sym, listed = true }
      elseif xray then s = false
      elseif name:find("bedrock") then s = { color = colors.gray }
      else s = { stone = true } end
    end
    styles[id] = s
    return s
  end

  local rows = {}
  for j = 1, RH do
    local v = (1 - 2 * (j - 0.5) / RH) * tf * aspect
    local T, F = {}, {}
    for i = 1, RW do
      local u = (2 * (i - 0.5) / RW - 1) * tf
      local dx, dy, dz = fx + u * rx + v * ux, fy + u * ry + v * uy, fz + u * rz + v * uz
      local len = sqrt(dx * dx + dy * dy + dz * dz)
      dx, dy, dz = dx / len, dy / len, dz / len
      local ch, col = " ", colors.black

      local t0, t1 = 0, farT
      if box then
        local a, b = clipBox(ox, oy, oz, dx, dy, dz, box)
        if a then t0, t1 = math.max(0, a), math.min(farT, b) else t1 = -1 end
      end
      if t0 <= t1 then
        -- 3D DDA (Amanatides-Woo), kutunun giris noktasindan basla
        local px, py, pz = ox + dx * (t0 + 1e-4), oy + dy * (t0 + 1e-4), oz + dz * (t0 + 1e-4)
        local x, y, z = floor(px), floor(py), floor(pz)
        local sx = dx > 0 and 1 or -1
        local sy = dy > 0 and 1 or -1
        local sz = dz > 0 and 1 or -1
        local tdx = dx ~= 0 and abs(1 / dx) or huge
        local tdy = dy ~= 0 and abs(1 / dy) or huge
        local tdz = dz ~= 0 and abs(1 / dz) or huge
        local tmx = dx ~= 0 and ((dx > 0 and (x + 1 - px) or (px - x)) * tdx) or huge
        local tmy = dy ~= 0 and ((dy > 0 and (y + 1 - py) or (py - y)) * tdy) or huge
        local tmz = dz ~= 0 and ((dz > 0 and (z + 1 - pz) or (pz - z)) * tdz) or huge
        local t, face = t0, 0
        local first = true
        while t <= t1 do
          if not first then
            if tmx < tmy and tmx < tmz then x = x + sx; t = t0 + tmx; tmx = tmx + tdx; face = 1
            elseif tmy < tmz then y = y + sy; t = t0 + tmy; tmy = tmy + tdy; face = 2
            else z = z + sz; t = t0 + tmz; tmz = tmz + tdz; face = 3 end
            if t > t1 then break end
          end
          first = false
          local o = occ[okey(x, y, z)]
          if o then ch, col = o.c, o.fg; break end
          local cx, cz = floor(x / 16), floor(z / 16)
          local k = cx * 65536 + cz
          if k ~= lastK then lastK = k; cells = Map.cells(cx, cz) end
          local id = cells[((y + 64) * 16 + (z % 16)) * 16 + (x % 16)]
          if id then
            local s = styleOf(id)
            if s then
              local rel = U.clamp((t - nearT) / span, 0, 0.999)
              local idx = math.min(NR, 1 + floor(sqrt(rel) * NR))   -- karekok: yakin mesafeler de ayrissin
              ch = RAMP:sub(idx, idx)
              if s.listed then
                col = s.color
                if col == colors.black then col = colors.gray end
                if (t - nearT) < 6 and s.sym ~= " " then ch = s.sym end
              elseif s.stone then
                -- yuzeye gore golge: ust/alt acik, x yuzu orta, z yuzu koyu; uzak her sey koyu
                if rel > 0.6 then col = colors.gray
                elseif face == 2 then col = colors.white
                elseif face == 1 then col = colors.lightGray
                else col = colors.gray end
              else
                col = s.color
              end
              break
            end
          end
        end
      end
      if not isColor then col = colors.white end
      T[i], F[i] = ch, hex(col)
    end
    rows[j] = { table.concat(T), table.concat(F) }
    if j % 4 == 0 then os.queueEvent("hm_render"); os.pullEvent("hm_render") end
  end

  -- cozunurlugu ekrana genislet + nisangah
  local out = {}
  local bg = string.rep("f", W)
  for j = 1, H do
    local r = rows[math.min(RH, math.floor((j - 1) / res) + 1)]
    local t, f = r[1], r[2]
    if res > 1 then
      t = t:gsub(".", function(c) return c:rep(res) end)
      f = f:gsub(".", function(c) return c:rep(res) end)
    end
    if #t < W then t = t .. string.rep(" ", W - #t); f = f .. string.rep("f", W - #f) end
    t, f = t:sub(1, W), f:sub(1, W)
    out[j] = { t, f, bg }
  end
  local cj, ci = floor(H / 2) + 1, floor(W / 2) + 1
  local row = out[cj]
  if row and row[1]:sub(ci, ci) == " " then
    row[1] = row[1]:sub(1, ci - 1) .. "+" .. row[1]:sub(ci + 1)
    row[2] = row[2]:sub(1, ci - 1) .. hex(colors.red) .. row[2]:sub(ci + 1)
  end
  return out
end

function R.blit(target, frame, y0)
  for j, r in ipairs(frame) do
    target.setCursorPos(1, (y0 or 1) + j - 1)
    target.blit(r[1], r[2], r[3])
  end
end

-- Baslangic kamerasi: harita merkezine orbit; harita bossa verilen noktanin arkasinda
function R.defaultCamera(pos, heading)
  local c, r = R.mapCenter()
  if c then return R.newOrbit(c, r, heading) end
  if pos then return R.cameraBehind(pos, heading, 4) end
  return R.newCamera({ x = 0, y = 64, z = 0 }, 0)
end

return R
