-- HARITA: kus bakisi harita (ust = kuzey). Kullandigi servisler:
--   mapdata (bloklar), gps (sen), hive (turtle'lar, karakollar), waypoints (konumlar),
--   drone (drone), target (hedef cizgisi / ok)
-- Acilis argumanlari: { target = hedef, center = true } -> hedefi secer, haritayi ona ortalar.
-- Dokunma: turtle / konum / drone / karakol sec (tekrar dokununca ayrintisi), bos hucre: blok adi
-- ve "+KONUM". Surukle: kaydir. Klavye: oklar, +/- kat, z olcek, b beni ortala, h hedef, y yol, k konum.
local PASSABLE = { air = true, cave_air = true, void_air = true, water = true, lava = true }

local A = { name = "HARITA", color = colors.cyan, single = true, gpsFast = true, mapSync = true }

-- Harita gorunumu uygulama kapansa da korunur
local M = { center = "me", panX = 0, panZ = 0, dy = 0, s = 1, cell = nil, press = nil, dragged = false }
local rect

function A.summary()
  local me = OS.svc.gps.me
  return (me and ("sen: " .. U.key(me)) or "GPS yok") .. "  " .. OS.svc.mapdata.count .. " chunk", colors.black
end

-- Hucre gorunumu ve onemi (olcek >1 iken s*s blogun en onemlisi gosterilir)
local function cellStyle(name)
  if not name then return 0, " ", colors.black, colors.black end
  if PASSABLE[name] then
    if name == "water" then return 2, "~", colors.lightBlue, colors.blue end
    if name == "lava" then return 3, "~", colors.yellow, colors.orange end
    return 2, " ", colors.gray, colors.gray
  end
  local e = OS.svc.mapdata.styles[name]
  if e then
    local c = e.color or colors.white
    return e.list == "focus" and 5 or 4, e.sym or " ", UI.DARK[c] and colors.white or colors.black, c
  end
  if name:find("bedrock") then return 1, "#", colors.gray, colors.black end
  return 1, " ", colors.lightGray, colors.lightGray
end

-- Merkez: sen (GPS), hedef, ya da ilk bulunan ekip/turtle/karakol
local function base()
  local T, me = OS.svc.target, OS.svc.gps.me
  local tp = T.pos()
  if M.center == "target" and tp then return tp end
  if me then return me end
  if tp then return tp end
  local hive = OS.svc.hive
  local s = hive.data()
  if s then
    for _, t in ipairs(s.teams) do
      if not t.parent then
        local id = hive.teamLeader(t)
        if id then return s.byId[id].pos end
      end
    end
    for _, t in ipairs(s.turtles) do if t.pos then return t.pos end end
    for _, o in ipairs(s.outposts) do if o.pos then return o.pos end end
  end
  return { x = 0, y = 64, z = 0 }
end

local Y0 = 2
local function view()
  local b = base()
  local w, h = UI.W, UI.H - 3      -- satir 2..H-2 harita, H-1 bilgi, H dugmeler
  local cx, cz, y = b.x + M.panX, b.z + M.panZ, b.y + M.dy
  return { cx = cx, cz = cz, y = y, w = w, h = h, s = M.s,
    x0 = cx - math.floor(w / 2) * M.s, z0 = cz - math.floor(h / 2) * M.s }
end

-- Bir hucrenin en onemli blogu ve koordinati
local function bestIn(v, col, row)
  local bx, bz = v.x0 + col * v.s, v.z0 + row * v.s
  local best, name, px, pz = -1, nil, bx, bz
  local ch, fg, bg = " ", colors.black, colors.black
  for dz = 0, v.s - 1 do
    for dx = 0, v.s - 1 do
      local n = OS.svc.mapdata.get(bx + dx, v.y, bz + dz)
      local p, c2, f2, b2 = cellStyle(n)
      if p > best then best, name, px, pz, ch, fg, bg = p, n, bx + dx, bz + dz, c2, f2, b2 end
    end
  end
  return ch, fg, bg, name, px, pz
end

local function newWaypoint(pos)
  OS.open("konumlar", { new = pos or true }, function(w)
    if w then OS.svc.target.set({ kind = "wp", id = w.id }) end
  end)
end

local function drawMap()
  local T, hive, me = OS.svc.target, OS.svc.hive, OS.svc.gps.me
  local W, H = UI.W, UI.H
  local v = view()
  OS.svc.mapdata.setCenter({ x = v.cx, z = v.cz })
  local w, h = v.w, v.h
  local T_, F_, B_ = {}, {}, {}
  for r = 0, h - 1 do
    T_[r], F_[r], B_[r] = {}, {}, {}
    for c = 0, w - 1 do
      local ch, fg, bg = bestIn(v, c, r)
      T_[r][c], F_[r][c], B_[r][c] = ch, fg, bg
    end
  end
  local function cellOf(p)
    local c, r = math.floor((p.x - v.x0) / v.s), math.floor((p.z - v.z0) / v.s)
    if c < 0 or c >= w or r < 0 or r >= h then return nil end
    return c, r
  end
  local prio = {}
  local function put(p, ch, fg, pr, bg)
    local c, r = cellOf(p)
    if not c then return end
    local k = r * w + c
    if prio[k] and prio[k] >= pr then return end
    prio[k] = pr
    T_[r][c], F_[r][c] = ch, fg
    if bg then B_[r][c] = bg
    elseif B_[r][c] == colors.gray or B_[r][c] == fg then B_[r][c] = colors.black end
  end
  -- hedefe giden cizgi (senden hedefe, yatay duzlemde)
  local tgt = T.get()
  local tp = T.pos()
  if me and tp then
    local x0, z0 = (me.x - v.x0) / v.s, (me.z - v.z0) / v.s
    local x1, z1 = (tp.x - v.x0) / v.s, (tp.z - v.z0) / v.s
    local n = math.floor(math.max(math.abs(x1 - x0), math.abs(z1 - z0)))
    for i = 1, n - 1 do
      local c = math.floor(x0 + (x1 - x0) * i / n + 0.5)
      local r = math.floor(z0 + (z1 - z0) * i / n + 0.5)
      if c >= 0 and c < w and r >= 0 and r < h and i % 2 == 0 then
        prio[r * w + c] = 1
        T_[r][c], F_[r][c] = "\7", colors.yellow
        if B_[r][c] == colors.yellow then F_[r][c] = colors.black end
      end
    end
  end
  local s = hive.data()
  if s then
    for _, o in ipairs(s.outposts) do
      if o.pos and math.abs(o.pos.y - v.y) <= 1 then put(o.pos, "K", colors.orange, 3) end
      for _, p in ipairs(o.points or {}) do
        if p.pos and p.pos.y == v.y then put(p.pos, p.type == "fuel" and "Y" or "B", colors.orange, 2) end
      end
    end
    for _, t in ipairs(s.turtles) do
      if t.pos then
        local dy = t.pos.y - v.y
        if dy == 0 then
          local fg = t.online and (t.busy and colors.yellow or colors.white) or colors.red
          put(t.pos, t.char or "?", fg, 10)
        elseif math.abs(dy) <= 3 then
          put(t.pos, t.char or "?", t.online and colors.lightGray or colors.red, 5)
        end
      end
    end
  end
  -- kayitli konumlar: bas harfi, kendi renginde (ayni katta zemin, yakin katta yazi rengi)
  for _, wp in ipairs(OS.svc.waypoints.list) do
    local dy = wp.y - v.y
    local ch = (wp.name .. "?"):sub(1, 1)
    if dy == 0 then put(wp, ch:upper(), UI.ink(wp.color), 6, wp.color)
    elseif math.abs(dy) <= 3 then put(wp, ch:lower(), wp.color, 4) end
  end
  -- drone (havada oldugu icin her katta; baglanti yoksa son bilinen yeri gri)
  local dr = OS.svc.drone
  if dr.pos then put(dr.pos, "D", colors.black, 15, dr.live() and colors.orange or colors.lightGray) end
  if tgt and tgt.kind == "pos" and tp and math.abs(tp.y - v.y) <= 3 then put(tp, "X", colors.white, 8, colors.red) end
  -- hedef (yanip soner)
  if tp and (math.abs(tp.y - v.y) <= 3 or tgt.kind == "drone") and (os.clock() * 2) % 2 < 1.2 then
    local c, r = cellOf(tp)
    if c then T_[r][c] = T_[r][c] == " " and "X" or T_[r][c]; F_[r][c], B_[r][c] = colors.black, colors.white end
  end
  if me then put(me, "\2", colors.magenta, 20, math.abs(me.y - v.y) <= 2 and colors.white or nil) end
  -- hedef ekran disindaysa kenarda ok
  if tp and not cellOf(tp) then
    local dx, dz = (tp.x - v.cx) / v.s, (tp.z - v.cz) / v.s
    local hw, hh = (w - 1) / 2, (h - 1) / 2
    local k = math.max(math.abs(dx) / hw, math.abs(dz) / hh)
    local c = math.floor(hw + dx / k + 0.5)
    local r = math.floor(hh + dz / k + 0.5)
    c, r = math.max(0, math.min(w - 1, c)), math.max(0, math.min(h - 1, r))
    local arrow = ({ "^", "/", ">", "\\", "v", "/", "<", "\\" })[U.sectorOf(U.angleOf(dx, dz)) + 1]
    T_[r][c], F_[r][c], B_[r][c] = arrow, colors.black, colors.yellow
  end
  for r = 0, h - 1 do
    local t, f, b = {}, {}, {}
    for c = 0, w - 1 do t[c + 1], f[c + 1], b[c + 1] = T_[r][c], UI.hex(F_[r][c]), UI.hex(B_[r][c]) end
    term.setCursorPos(1, Y0 + r)
    term.blit(table.concat(t), table.concat(f), table.concat(b))
  end
  rect = { x1 = 1, y1 = Y0, x2 = w, y2 = Y0 + h - 1, v = v }

  -- bilgi satiri
  local iy = H - 1
  UI.fillLine(iy, colors.black)
  local info, col, infoW = nil, colors.lightGray, W
  local cl = M.cell
  if cl and U.now() - cl.at < 6 then
    info, col = ("%d,%d,%d %s"):format(cl.x, cl.y, cl.z, cl.name and U.short(cl.name) or "bilinmiyor"), colors.white
    infoW = W - 6
    UI.btn(W - 5, iy, "+KONUM", colors.lime, colors.black, function()
      M.cell = nil
      newWaypoint({ x = cl.x, y = cl.y, z = cl.z })
    end)
  elseif tgt then
    local rt = T.route()
    local lab = T.label()
    if tgt.kind == "turtle" and s and s.byId[tgt.id] and not s.byId[tgt.id].online then lab = lab .. " KAYIP" end
    if rt then info = "> " .. lab .. " " .. U.routeShort(rt)
    elseif tp then info = "> " .. lab .. " " .. U.key(tp) .. (me and "" or " (GPS yok)")
    else info = "> " .. lab .. " konumu bilinmiyor" end
    col = colors.yellow
    UI.area(1, iy, W, iy, function() OS.open("pusula") end)
  elseif me then
    info, col = "Sen: " .. U.key(me), colors.magenta
  else
    info, col = "GPS yok - merkez " .. v.cx .. "," .. v.y .. "," .. v.cz, colors.orange
  end
  UI.text(1, iy, U.fit(info, infoW), col)

  -- dugmeler
  local by = H
  UI.fillLine(by, colors.gray)
  local x = 1
  x = UI.btn(x, by, "-", colors.lightGray, colors.black, function() M.dy = M.dy - 1 end)
  local yl = ("y%d"):format(v.y)
  UI.text(x, by, yl, M.dy ~= 0 and colors.yellow or colors.white, colors.gray); x = x + #yl
  x = UI.btn(x, by, "+", colors.lightGray, colors.black, function() M.dy = M.dy + 1 end) + 1
  x = UI.btn(x, by, "x" .. M.s, colors.lightGray, colors.black, function()
    M.s = (M.s == 1 and 2) or (M.s == 2 and 4) or 1
  end) + 1
  x = UI.btn(x, by, "BEN", (M.center == "me" and M.panX == 0 and M.panZ == 0) and colors.magenta or colors.lightGray,
    colors.black, function() M.center, M.panX, M.panZ, M.dy = "me", 0, 0, 0 end) + 1
  x = UI.btn(x, by, "HEDEF", colors.lightGray, colors.black, function() OS.open("hedef") end) + 1
  if tgt and x + 2 <= W then UI.btn(x, by, "YOL", colors.lime, colors.black, function() OS.open("pusula") end) end
end

-- Haritada bir hucreye dokunuldu
local function tap(sx, sy)
  if not rect then return end
  local T, hive = OS.svc.target, OS.svc.hive
  local v = rect.v
  local col, row = sx - 1, sy - rect.y1
  local bx, bz = v.x0 + col * v.s, v.z0 + row * v.s
  local function inCell(p) return p.x >= bx and p.x < bx + v.s and p.z >= bz and p.z < bz + v.s end
  local s = hive.data()
  -- turtle (once ayni kat)
  local best, bestDy
  for _, t in ipairs(s and s.turtles or {}) do
    if t.pos and inCell(t.pos) and math.abs(t.pos.y - v.y) <= 3 then
      local d = math.abs(t.pos.y - v.y)
      if not bestDy or d < bestDy then best, bestDy = t, d end
    end
  end
  if best then
    if T.is("turtle", best.id) then OS.open("madenci", { turtle = best.id })
    else T.set({ kind = "turtle", id = best.id }); M.cell = nil end
    return
  end
  -- kayitli konum
  local wb, wd
  for _, wp in ipairs(OS.svc.waypoints.list) do
    if inCell(wp) and math.abs(wp.y - v.y) <= 3 then
      local d = math.abs(wp.y - v.y)
      if not wd or d < wd then wb, wd = wp, d end
    end
  end
  if wb then
    if T.is("wp", wb.id) then OS.open("konumlar", { edit = wb.id })
    else T.set({ kind = "wp", id = wb.id }); M.cell = nil end
    return
  end
  local dp = OS.svc.drone.pos
  if dp and inCell(dp) then
    if T.is("drone") then OS.open("drone") else T.set({ kind = "drone" }); M.cell = nil end
    return
  end
  for _, o in ipairs(s and s.outposts or {}) do
    if o.pos and inCell(o.pos) then
      T.set({ kind = "pos", pos = o.pos, label = "K " .. o.name }); M.cell = nil
      return
    end
  end
  local _, _, _, name, px, pz = bestIn(v, col, row)
  M.cell = { x = px, y = v.y, z = pz, name = name, at = U.now() }
end

local function inMap(x, y) return rect and x >= rect.x1 and x <= rect.x2 and y >= rect.y1 and y <= rect.y2 end

function A.new(args)
  local self = {}

  function self.reopen(a)
    a = a or {}
    if a.target then
      OS.svc.target.set(a.target)
      if a.center or not OS.svc.gps.me then M.center = "target" end
      M.panX, M.panZ, M.dy, M.cell = 0, 0, 0, nil
    end
  end
  self.reopen(args)

  function self.title()
    return "HARITA  K^", OS.svc.mapdata.syncText()
  end

  self.draw = drawMap

  function self.event(ev)
    local e = ev[1]
    if e == "mouse_click" then
      if inMap(ev[3], ev[4]) then M.press, M.dragged = { x = ev[3], y = ev[4] }, false; return true end
      M.press = nil
    elseif e == "mouse_drag" and M.press then
      local dx, dy = ev[3] - M.press.x, ev[4] - M.press.y
      if dx ~= 0 or dy ~= 0 then
        M.panX, M.panZ = M.panX - dx * M.s, M.panZ - dy * M.s
        M.press, M.dragged = { x = ev[3], y = ev[4] }, true
      end
      return true
    elseif e == "mouse_up" and M.press then
      local wasTap = not M.dragged
      M.press = nil
      if wasTap and inMap(ev[3], ev[4]) then tap(ev[3], ev[4]) end
      return true
    elseif e == "mouse_scroll" then
      M.dy = M.dy - ev[2]
      return true
    elseif e == "key" then
      local k = ev[2]
      local step = math.max(1, math.floor(UI.W / 4)) * M.s
      if k == keys.left then M.panX = M.panX - step
      elseif k == keys.right then M.panX = M.panX + step
      elseif k == keys.up then M.panZ = M.panZ - step
      elseif k == keys.down then M.panZ = M.panZ + step
      else return false end
      return true
    elseif e == "char" then
      local c = ev[2]
      if c == "+" or c == "=" then M.dy = M.dy + 1
      elseif c == "-" then M.dy = M.dy - 1
      elseif c == "z" then M.s = (M.s == 1 and 2) or (M.s == 2 and 4) or 1
      elseif c == "b" then M.center, M.panX, M.panZ, M.dy = "me", 0, 0, 0
      elseif c == "h" then OS.open("hedef")
      elseif c == "y" then OS.open("pusula")
      elseif c == "k" then newWaypoint()
      else return false end
      return true
    end
    return false
  end

  return self
end

return A
