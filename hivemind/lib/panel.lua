-- Monitor kontrol paneli.
-- Ust bar: suruler ve bagimsiz birimler (grup/solo) sekme olarak.
-- Suru secilince katmanlari (gruplari) listelenir; bir gruba dokununca grup detayi acilir.
-- Sol taraf: kesfedilen 3B haritanin secilen Y katmanindan kusbakisi gorunumu.
local U = require("lib.util")
local cfg = require("lib.config")
local Map = require("lib.map")

local P = { selName = nil, sub = nil, y = nil, follow = true, panX = 0, panZ = 0, buttons = {}, mon = nil }

local ORE_COLORS = {
  coal = colors.brown, iron = colors.pink, copper = colors.orange, gold = colors.yellow,
  redstone = colors.red, lapis = colors.blue, diamond = colors.lightBlue, emerald = colors.lime,
  ancient_debris = colors.purple, quartz = colors.white,
}
local DARK = { [colors.brown] = true, [colors.blue] = true, [colors.purple] = true, [colors.red] = true, [colors.black] = true, [colors.gray] = true }

local SLOT_CHAR = { leader = "@", L1 = "<", L2 = "<", L3 = "<", R1 = ">", R2 = ">", R3 = ">", M = "M", S1 = "s", S2 = "s" }

local STATE_COLOR = {
  idle = colors.lightGray, ready = colors.cyan, deploying = colors.yellow, mining = colors.lime,
  paused = colors.orange, recalling = colors.magenta, parked = colors.white, error = colors.red,
}

local function hex(c)
  return string.format("%x", math.floor(math.log(c) / math.log(2) + 0.5))
end

local function cellStyle(name)
  if not name then return " ", colors.black, colors.black end
  if U.PASSABLE[name] then
    if name == "water" then return "~", colors.lightBlue, colors.blue end
    if name == "lava" then return "~", colors.yellow, colors.orange end
    return " ", colors.gray, colors.gray
  end
  if U.isOre(name, cfg) then
    local bg = ORE_COLORS[U.oreType(name)] or colors.magenta
    return "*", DARK[bg] and colors.white or colors.black, bg
  end
  if name:find("bedrock") then return "#", colors.gray, colors.black end
  return " ", colors.lightGray, colors.lightGray
end

-- Sekmeler: once suruler, sonra suruye bagli olmayan birimler
local function tabs(ctl)
  local r = {}
  local sn, un = {}, {}
  for n in pairs(ctl.swarms) do sn[#sn + 1] = n end
  for n, u in pairs(ctl.units) do if not u.parent then un[#un + 1] = n end end
  table.sort(sn); table.sort(un)
  for _, n in ipairs(sn) do r[#r + 1] = { name = n, e = ctl.swarms[n], label = "#" .. n } end
  for _, n in ipairs(un) do
    local u = ctl.units[n]
    r[#r + 1] = { name = n, e = u, label = (u.kind == "solo" and "." or "") .. n }
  end
  return r
end

local function btn(x, y, label, bg, fn)
  local mon = P.mon
  mon.setCursorPos(x, y)
  mon.setBackgroundColor(bg)
  mon.setTextColor(DARK[bg] and colors.white or colors.black)
  mon.write(label)
  P.buttons[#P.buttons + 1] = { x1 = x, x2 = x + #label - 1, y = y, fn = fn }
  mon.setBackgroundColor(colors.black)
  return x + #label + 1
end

local function text(x, y, s, fg, maxw)
  local mon = P.mon
  if maxw then s = tostring(s):sub(1, maxw) end
  mon.setCursorPos(x, y)
  mon.setBackgroundColor(colors.black)
  mon.setTextColor(fg or colors.white)
  mon.write(s)
end

local function actionButtons(ctl, e, sx, y)
  local function act(a)
    return function()
      local ok, err = ctl.action(e, a)
      if not ok then ctl.log("[" .. e.name .. "] " .. a .. ": " .. tostring(err)) end
    end
  end
  local bx = btn(sx, y, "DEPLOY", colors.yellow, act("deploy"))
  bx = btn(bx, y, "START", colors.lime, act("start"))
  btn(bx, y, "PAUSE", colors.orange, act("pause"))
  y = y + 2
  bx = btn(sx, y, "RECALL", colors.magenta, act("recall"))
  bx = btn(bx, y, "STOP", colors.red, act("stop"))
  btn(bx, y, "FILL", colors.cyan, function() ctl.fill(e) end)
  return y + 2
end

-- Grup/solo detayi
local function drawUnit(ctl, u, sx, y, SW, H)
  if u.parent then
    btn(sx, y, "< " .. u.parent, colors.lightGray, function() P.sub = nil end)
    y = y + 1
  end
  text(sx, y, (u.kind == "solo" and "Solo: " or "Grup: ") .. u.name, colors.yellow, SW); y = y + 1
  text(sx, y, "Durum: " .. u.state, STATE_COLOR[u.state] or colors.white, SW); y = y + 1
  text(sx, y, u.msg or "", colors.lightGray, SW); y = y + 1
  text(sx, y, ("s=%d d=%d %s"):format(u.s, u.d, U.dirName(u.heading)), colors.lightGray, SW); y = y + 1
  text(sx, y, "Bas: " .. (u.origin and U.key(u.origin) or "(lider konumu)"), colors.lightGray, SW); y = y + 1
  local on, tot = u:onlineCount()
  text(sx, y, ("Uye: %d/%d  Rota: %d"):format(on, tot, u.cfg.length), colors.lightGray, SW); y = y + 2
  if not u.parent then y = actionButtons(ctl, u, sx, y) end

  for _, slot in ipairs(u:slotList()) do
    if y >= H then break end
    local m = u:member(slot)
    local line, col
    if not m then
      line, col = ("%-6s --"):format(slot), colors.gray
    else
      local busy = u.busy[slot] and "*" or " "
      line = ("%-6s%s#%-3d F%-6s %s"):format(slot, busy, m.id, tostring(m.fuel or "?"), tostring(m.state or "?"))
      col = U.online(m) and (u.busy[slot] and colors.yellow or colors.lime) or colors.red
      if m.full then col = colors.orange end
    end
    text(sx, y, line, col, SW); y = y + 1
  end
  y = y + 1
  if y < H then
    local act = 0
    for _ in pairs(u.ops) do act = act + 1 end
    text(sx, y, ("Damar:%d Kuyruk:%d Atla:%d"):format(act, #u.queue, u.stats.skipped), colors.white, SW); y = y + 1
  end
  if y < H then text(sx, y, ("Toplam damar:%d Adim:%d"):format(u.stats.veins, u.stats.steps), colors.white, SW); y = y + 1 end
  return y
end

-- Suru ozeti: katmanlar
local function drawSwarm(ctl, sw, sx, y, SW, H)
  text(sx, y, "SURU: " .. sw.name, colors.yellow, SW); y = y + 1
  text(sx, y, "Durum: " .. sw.state, STATE_COLOR[sw.state] or colors.white, SW); y = y + 1
  text(sx, y, sw.msg or "", colors.lightGray, SW); y = y + 1
  text(sx, y, ("Rota:%d Kat arasi:%d Fark:%d"):format(sw.cfg.length, sw.cfg.layerGap, sw.cfg.maxLag), colors.lightGray, SW); y = y + 1
  text(sx, y, "Bas: " .. (sw.origin and U.key(sw.origin) or "(1. grup lideri)") .. " " .. U.dirName(sw.heading), colors.lightGray, SW); y = y + 2
  y = actionButtons(ctl, sw, sx, y)
  text(sx, y, "Katmanlar (dokun: detay)", colors.white, SW); y = y + 1
  local gs = sw:groupList()
  for i = #gs, 1, -1 do   -- en ust katman en ustte
    if y >= H then break end
    local g = gs[i]
    local on, tot = g:onlineCount()
    local act = 0
    for _ in pairs(g.ops) do act = act + 1 end
    local label = ("%d %-8s %-9s s%-4d %d/%d d%d"):format(i, g.name:sub(1, 8), g.state, g.s, on, tot, act)
    btn(sx, y, label:sub(1, SW), STATE_COLOR[g.state] or colors.lightGray, function() P.sub = g.name end)
    y = y + 1
  end
  return y + 1
end

function P.draw(ctl)
  local mon = P.mon
  local W, H = mon.getSize()
  P.buttons = {}
  mon.setBackgroundColor(colors.black)
  mon.clear()

  local list = tabs(ctl)
  local cur
  for _, t in ipairs(list) do if t.name == P.selName then cur = t end end
  if not cur and #list > 0 then cur = list[1]; P.selName = cur.name; P.sub = nil end
  local isSwarm = cur and getmetatable(cur.e) == ctl.Swarm
  local unit = cur and (isSwarm and (P.sub and ctl.units[P.sub]) or (not isSwarm and cur.e)) or nil
  if isSwarm and P.sub and not unit then P.sub = nil end

  -- ust bar
  mon.setCursorPos(1, 1)
  mon.setBackgroundColor(colors.gray)
  mon.clearLine()
  mon.setTextColor(colors.yellow)
  mon.write(" HIVEMIND ")
  local x = 12
  for _, t in ipairs(list) do
    if x + #t.label + 2 > W - 4 then break end
    x = btn(x, 1, " " .. t.label .. " ", t == cur and colors.lime or colors.lightGray, function()
      P.selName = t.name; P.sub = nil; P.panX, P.panZ = 0, 0
    end)
  end
  btn(x, 1, " + ", colors.cyan, function() local g = ctl.newUnit(nil, "group"); if g then P.selName = g.name end end)

  local SW = math.min(32, math.floor(W * 0.45))
  local mapW, mapH = W - SW - 1, H - 1
  local sx = mapW + 2

  -- harita merkezi: secili grubun / surunun ilk grubunun lideri
  local focus = unit or (isSwarm and cur.e:groupList()[1]) or nil
  local center
  if focus then
    local L = focus:member("leader")
    if L and L.pos then center = L.pos elseif focus.origin then center = focus.origin end
  end
  if not center then
    for _, m in pairs(ctl.members) do if m.pos then center = m.pos; break end end
  end
  center = center or { x = 0, y = 64, z = 0 }
  if P.follow or not P.y then P.y = center.y end
  local cx, cz = center.x + P.panX, center.z + P.panZ

  local occ = {}
  for _, m in pairs(ctl.members) do
    if m.pos and m.pos.y == P.y then
      local u = m.unit and ctl.units[m.unit]
      local fg = U.online(m) and colors.white or colors.red
      if u and u.busy[m.slot or ""] then fg = colors.yellow end
      occ[m.pos.x .. "," .. m.pos.z] = { c = m.slot and SLOT_CHAR[m.slot] or "?", fg = fg }
    end
  end

  local x0, z0 = cx - math.floor(mapW / 2), cz - math.floor(mapH / 2)
  for row = 1, mapH do
    local z = z0 + row - 1
    local t, f, b = {}, {}, {}
    for col = 1, mapW do
      local xx = x0 + col - 1
      local ch, fg, bg = cellStyle(Map.get(xx, P.y, z))
      local o = occ[xx .. "," .. z]
      if o then ch, fg = o.c, o.fg; if bg == colors.gray then bg = colors.black end end
      t[col], f[col], b[col] = ch, hex(fg), hex(bg)
    end
    mon.setCursorPos(1, row + 1)
    mon.blit(table.concat(t), table.concat(f), table.concat(b))
  end

  -- yan panel
  local y = 2
  if not cur then
    text(sx, y, "Birim yok. [+] grup olusturur.", colors.white, SW); y = y + 1
    text(sx, y, "Terminal: solo/group/swarm", colors.lightGray, SW); y = y + 1
  elseif unit then
    y = drawUnit(ctl, unit, sx, y, SW, H)
  else
    y = drawSwarm(ctl, cur.e, sx, y, SW, H)
  end

  -- harita kontrolleri
  if y < H then
    y = y + 1
    local bx = btn(sx, y, "Y-", colors.lightGray, function() P.follow = false; P.y = P.y - 1 end)
    text(bx, y, ("Y=%d"):format(P.y), colors.white); bx = bx + 6
    bx = btn(bx, y, "Y+", colors.lightGray, function() P.follow = false; P.y = P.y + 1 end)
    btn(bx, y, P.follow and "TAKIP" or "takip", P.follow and colors.lime or colors.gray, function() P.follow = not P.follow end)
    y = y + 1
  end
  if y < H then
    local bx = btn(sx, y, "<", colors.lightGray, function() P.panX = P.panX - math.floor(mapW / 3) end)
    bx = btn(bx, y, "^", colors.lightGray, function() P.panZ = P.panZ - math.floor(mapH / 3) end)
    bx = btn(bx, y, "v", colors.lightGray, function() P.panZ = P.panZ + math.floor(mapH / 3) end)
    bx = btn(bx, y, ">", colors.lightGray, function() P.panX = P.panX + math.floor(mapW / 3) end)
    btn(bx, y, "ORTALA", colors.lightGray, function() P.panX, P.panZ = 0, 0; P.follow = true end)
    y = y + 2
  end

  local remain = H - y + 1
  if remain > 0 then
    local logs = ctl.logs
    for i = math.max(1, #logs - remain + 1), #logs do
      text(sx, y, logs[i], colors.lightGray, SW); y = y + 1
    end
  end
end

function P.touch(ctl, x, y)
  for _, b in ipairs(P.buttons) do
    if y == b.y and x >= b.x1 and x <= b.x2 then
      local ok, err = pcall(b.fn)
      if not ok then ctl.log("Panel hatasi: " .. tostring(err)) end
      return
    end
  end
end

function P.run(ctl)
  P.mon = peripheral.find("monitor")
  if not P.mon then
    ctl.log("Monitor bulunamadi, panel kapali")
    return
  end
  if P.mon.setTextScale then P.mon.setTextScale(0.5) end
  local timer = os.startTimer(1)
  pcall(P.draw, ctl)
  while true do
    local ev, a, b, c = os.pullEvent()
    if ev == "timer" and a == timer then
      local ok, err = pcall(P.draw, ctl)
      if not ok then ctl.log("Panel cizim hatasi: " .. tostring(err)) end
      timer = os.startTimer(1)
    elseif ev == "monitor_touch" then
      P.touch(ctl, b, c)
      pcall(P.draw, ctl)
    elseif ev == "monitor_resize" or ev == "peripheral" then
      P.mon = peripheral.find("monitor") or P.mon
    end
  end
end

return P
