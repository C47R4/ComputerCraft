-- PUSULA (yol tarifi): hedef servisindeki hedefe yon, yatay mesafe ve kat farki.
-- Biraz yuruyunce ok yurudugun yone gore doner (gps.heading()).
-- Acilis argumani: { target = hedef } -> once hedefi secer.
local A = { name = "PUSULA", color = colors.yellow, single = true, gpsFast = true, mapSync = true }

local VEC8 = { { 0, -1 }, { 1, -1 }, { 1, 0 }, { 1, 1 }, { 0, 1 }, { -1, 1 }, { -1, 0 }, { -1, -1 } }
local SPOKE = { "|", "/", "-", "\\", "|", "/", "-", "\\" }
local HEAD = { "^", "/", ">", "\\", "v", "/", "<", "\\" }
local AGENT_TR = {
  ["goto"] = "yuruyor", vein = "damar kaziyor", follow = "konvoyda", park = "park ediyor", service = "hizmet aliyor",
  feed = "yakit veriyor", approach = "yaklasiyor", idle = "bekliyor", stop = "durdu", calibrate = "GPS ayari",
  ["yol veriyor"] = "yol veriyor", boot = "aciliyor",
}

function A.summary()
  local T = OS.svc.target
  if not T.get() then return "hedef yok", colors.gray end
  local rt = T.route()
  return T.label() .. (rt and (" " .. U.routeShort(rt)) or ""), colors.black
end

local function draw()
  local W, H = UI.W, UI.H
  local T, hive = OS.svc.target, OS.svc.hive
  local tgt, tp, me = T.get(), T.pos(), OS.svc.gps.me
  if not tgt then
    UI.text(2, 3, "Hedef secilmedi.", colors.orange)
    UI.btn(2, 5, " HEDEF SEC ", colors.lightGray, colors.black, function() OS.open("hedef") end)
    UI.btn(2, 7, " HARITA ", colors.lightGray, colors.black, function() OS.open("harita") end)
    return
  end
  local s = hive.data()
  local lab = T.label()
  if tgt.kind == "turtle" and s and s.byId[tgt.id] then
    local m = s.byId[tgt.id]
    lab = lab .. " " .. (m.unit and (m.unit .. "/" .. (m.slot == "leader" and "lider" or m.slot or "?")) or "bosta")
    local sub = m.online and (AGENT_TR[m.state] or tostring(m.state)) or ("KAYIP " .. U.dur(m.seenAgo or 0))
    UI.text(1, 3, " " .. U.fit(sub, W - 1), m.online and colors.lightGray or colors.red)
  elseif tgt.kind == "wp" and tp then
    UI.text(1, 3, " " .. U.fit(U.key(tp), W - 1), colors.lightGray)
  end
  UI.text(1, 2, " Hedef: " .. U.fit(lab, W - 8), colors.yellow)
  local rt = U.route(me, tp)
  local cx, cy = math.floor(W / 2) + 1, 9
  local head = OS.svc.gps.heading()
  -- pusula gulu
  local tsec = rt and U.sectorOf(rt.ang)
  local hsec = head and U.sectorOf(head) or 0
  local dsec = tsec and (tsec - hsec) % 8
  for d = 0, 7 do
    local v = VEC8[d + 1]
    local on = (d == dsec) and rt and rt.dist > 1
    for i = 1, 3 do
      local ch = (on and i == 3) and HEAD[d + 1] or SPOKE[d + 1]
      UI.text(cx + v[1] * i * 2, cy + v[2] * i, ch, on and colors.black or colors.gray, on and colors.yellow or colors.black)
    end
  end
  if head then
    UI.text(cx - 2, cy - 4, "ILERI", colors.white)
    UI.text(cx - 2, cy + 4, "GERI", colors.lightGray)
    UI.text(cx + 8, cy, "SAG", colors.lightGray)
    UI.text(cx - 10, cy, "SOL", colors.lightGray)
  else
    for d = 0, 7 do
      local v = VEC8[d + 1]
      local lbl = U.SECTOR_S[d + 1]
      UI.text(cx + v[1] * 8 - (v[1] == 0 and math.floor(#lbl / 2) or (v[1] < 0 and #lbl - 1 or 0)), cy + v[2] * 4, lbl,
        d == 0 and colors.red or colors.lightGray)
    end
  end
  UI.text(cx, cy, "\2", colors.magenta)

  local y = 15
  if not me then
    UI.text(2, y, "GPS yok!", colors.red)
    UI.text(2, y + 1, U.fit("GPS kulesinin menzilinde ol.", W - 2), colors.gray)
  elseif not tp then
    UI.text(2, y, "Hedefin konumu bilinmiyor.", colors.orange)
  elseif rt.dist <= 1 and rt.dy == 0 then
    UI.text(2, y, "HEDEFE VARDIN!", colors.lime)
  else
    if rt.dist > 1 then
      UI.text(2, y, rt.dist .. " blok " .. U.SECTOR[U.sectorOf(rt.ang) + 1], colors.white)
      local ew = rt.dx ~= 0 and (math.abs(rt.dx) .. (rt.dx > 0 and " dogu" or " bati")) or nil
      local ns = rt.dz ~= 0 and (math.abs(rt.dz) .. (rt.dz > 0 and " guney" or " kuzey")) or nil
      UI.text(2, y + 1, U.fit(table.concat({ ew, ns }, ", "), W - 2), colors.lightGray)
    else
      UI.text(2, y, "Tam ustunde / altinda", colors.white)
    end
    UI.text(2, y + 2, U.vertText(rt.dy, true), rt.dy == 0 and colors.lightGray or colors.cyan)
    if head then
      if rt.dist > 1 then UI.text(2, y + 3, U.fit("Yonun: " .. U.REL[dsec + 1], W - 2), colors.yellow) end
    else
      UI.text(2, y + 3, U.fit("(yurudukce ok sana gore doner)", W - 2), colors.gray)
    end
  end
  UI.fillLine(H, colors.gray)
  local x = UI.btn(1, H, " HARITA ", colors.lightGray, colors.black, function() OS.open("harita") end) + 1
  x = UI.btn(x, H, " HEDEF ", colors.lightGray, colors.black, function() OS.open("hedef") end) + 1
  if tgt.kind == "wp" and OS.svc.waypoints.get(tgt.id) then
    local id = tgt.id
    UI.btn(x, H, " DUZENLE ", colors.lightGray, colors.black, function() OS.open("konumlar", { edit = id }) end)
  end
end

function A.new(args)
  local self = { draw = draw }
  function self.reopen(a) if a and a.target then OS.svc.target.set(a.target) end end
  self.reopen(args)
  function self.title() return "PUSULA" end
  function self.event(ev)
    if ev[1] == "char" then
      if ev[2] == "h" then OS.open("hedef"); return true end
      if ev[2] == "m" then OS.open("harita"); return true end
    end
    return false
  end
  return self
end

return A
