-- Basit ASCII 3B goruntuleyici (voxel raycaster).
--
-- Scratch'teki "2D motorda 3D" raycaster'larin mantigi: ekrandaki her karakter icin
-- kameradan bir isin atilir ve kontrolcunun 3B haritasinda blok blok ilerlenir (3D DDA).
-- Isin ilk dolu bloga carpinca:
--   karakter = uzakliga gore  @ % # * + = - : .   (yakin -> uzak)
--   renk     = blok turune gore (listedeki bloklar kendi rengiyle, tas yuzeye gore golgeli)
-- Bilinmeyen hucreler ve hava saydamdir; boylece sadece turtle'larin gordugu yuzeyler cizilir.
-- XRAY modunda sadece focus/good bloklar ve turtle'lar gorunur (damarlari gormek icin).
local U = require("lib.util")
local Map = require("lib.map")
local Blocks = require("lib.blocks")

local R = {}

local floor, abs, sqrt, sin, cos, tan, huge = math.floor, math.abs, math.sqrt, math.sin, math.cos, math.tan, math.huge
local RAMP = "@%#*+=-:."
local NR = #RAMP

local function hex(c) return string.format("%x", math.floor(math.log(c) / math.log(2) + 0.5)) end

function R.newCamera(pos, heading)
  return {
    x = pos.x + 0.5, y = pos.y + 0.5, z = pos.z + 0.5,
    yaw = (heading or 0) * math.pi / 2,   -- 0 = kuzey (-z), pi/2 = dogu (+x)
    pitch = -0.1,
    fov = math.rad(75),
    maxDist = 32,
    xray = false,
    res = 1,          -- 1 = tam cozunurluk, 2 = yarim (hizli)
  }
end

-- Bir birimin liderinin biraz arkasinda baslayan kamera
function R.cameraBehind(pos, heading, back)
  local cam = R.newCamera(pos, heading)
  back = back or 4
  cam.x = cam.x - sin(cam.yaw) * back
  cam.z = cam.z + cos(cam.yaw) * back
  return cam
end

function R.basis(cam)
  local cy, sy, cp, sp = cos(cam.yaw), sin(cam.yaw), cos(cam.pitch), sin(cam.pitch)
  local fx, fy, fz = sy * cp, sp, -cy * cp
  local rx, ry, rz = cy, 0, sy
  -- up = right x forward
  local ux = ry * fz - rz * fy
  local uy = rz * fx - rx * fz
  local uz = rx * fy - ry * fx
  return fx, fy, fz, rx, ry, rz, ux, uy, uz
end

-- df: ileri, dr: saga, du: yukari (yatay duzlemde, bakis yonune gore)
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

function R.headingName(cam)
  local d = floor(cam.yaw / (math.pi / 2) + 0.5) % 4
  return U.dirName(d)
end

-- members -> { ["x,y,z"] = {c=karakter, fg=renk} }
function R.occupancy(members, slotChar)
  local occ = {}
  for _, m in pairs(members) do
    if m.pos then
      local fg = U.online(m) and colors.yellow or colors.red
      occ[m.pos.x .. "," .. m.pos.y .. "," .. m.pos.z] = { c = (m.slot and slotChar and slotChar[m.slot]) or "T", fg = fg }
    end
  end
  return occ
end

-- Kareyi hesapla. Donus: { {text, fg, bg}, ... } (H satir, W karakter, blit formatinda)
function R.render(cam, W, H, occ, isColor)
  occ = occ or {}
  local res = cam.res or 1
  local RW, RH = math.max(1, floor(W / res)), math.max(1, floor(H / res))
  local fx, fy, fz, rx, ry, rz, ux, uy, uz = R.basis(cam)
  local tf = tan(cam.fov / 2)
  local aspect = (RH * 9) / (RW * 6)   -- CC karakteri ~6x9 piksel
  local maxd = cam.xray and math.min(cam.maxDist, 28) or cam.maxDist
  local xray = cam.xray
  local ox, oy, oz = cam.x, cam.y, cam.z
  local pal = Map.pal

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

      -- 3D DDA (Amanatides-Woo)
      local x, y, z = floor(ox), floor(oy), floor(oz)
      local sx = dx > 0 and 1 or -1
      local sy = dy > 0 and 1 or -1
      local sz = dz > 0 and 1 or -1
      local tdx = dx ~= 0 and abs(1 / dx) or huge
      local tdy = dy ~= 0 and abs(1 / dy) or huge
      local tdz = dz ~= 0 and abs(1 / dz) or huge
      local tmx = dx ~= 0 and ((dx > 0 and (x + 1 - ox) or (ox - x)) * tdx) or huge
      local tmy = dy ~= 0 and ((dy > 0 and (y + 1 - oy) or (oy - y)) * tdy) or huge
      local tmz = dz ~= 0 and ((dz > 0 and (z + 1 - oz) or (oz - z)) * tdz) or huge
      local t, face = 0, 0
      local ch, col = " ", colors.black
      while t <= maxd do
        if tmx < tmy and tmx < tmz then x = x + sx; t = tmx; tmx = tmx + tdx; face = 1
        elseif tmy < tmz then y = y + sy; t = tmy; tmy = tmy + tdy; face = 2
        else z = z + sz; t = tmz; tmz = tmz + tdz; face = 3 end
        if t > maxd then break end
        local o = occ[x .. "," .. y .. "," .. z]
        if o then ch, col = o.c, o.fg; break end
        local cx, cz = floor(x / 16), floor(z / 16)
        local k = cx * 65536 + cz
        if k ~= lastK then lastK = k; cells = Map.cells(cx, cz) end
        local id = cells[((y + 64) * 16 + (z % 16)) * 16 + (x % 16)]
        if id then
          local s = styleOf(id)
          if s then
            local idx = math.min(NR, 1 + floor(sqrt(t / maxd) * NR))   -- karekok: yakin mesafeler de ayrissin
            ch = RAMP:sub(idx, idx)
            if s.listed then
              col = s.color
              if col == colors.black then col = colors.gray end
              if t < 6 and s.sym ~= " " then ch = s.sym end
            elseif s.stone then
              -- yuzeye gore golge: ust/alt acik, x yuzu orta, z yuzu koyu; uzak her sey koyu
              if t > maxd * 0.6 then col = colors.gray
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

return R
