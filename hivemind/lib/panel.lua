-- Monitor kontrol paneli: suru sekmeleri, komut dugmeleri, uye listesi ve
-- kesfedilen 3B haritanin secilen Y katmanindan kusbakisi gorunum.
local U = require("lib.util")
local cfg = require("lib.config")
local Map = require("lib.map")

local P = { sel = 1, y = nil, follow = true, panX = 0, panZ = 0, buttons = {}, mon = nil }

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

local function sortedSwarms(ctl)
  local names = {}
  for n in pairs(ctl.swarms) do names[#names + 1] = n end
  table.sort(names)
  return names
end

function P.selected(ctl)
  local names = sortedSwarms(ctl)
  if P.sel > #names then P.sel = math.max(1, #names) end
  return names[P.sel] and ctl.swarms[names[P.sel]] or nil, names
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

function P.draw(ctl)
  local mon = P.mon
  local W, H = mon.getSize()
  P.buttons = {}
  mon.setBackgroundColor(colors.black)
  mon.clear()

  local sw, names = P.selected(ctl)

  -- ust bar: sekmeler
  mon.setCursorPos(1, 1)
  mon.setBackgroundColor(colors.gray)
  mon.clearLine()
  local x = 1
  mon.setTextColor(colors.yellow)
  mon.write(" HIVEMIND ")
  x = 12
  for i, n in ipairs(names) do
    x = btn(x, 1, " " .. n .. " ", i == P.sel and colors.lime or colors.lightGray, function() P.sel = i; P.panX, P.panZ = 0, 0 end)
  end
  btn(x, 1, " + ", colors.cyan, function() ctl.newSwarm(nil); P.sel = #sortedSwarms(ctl) end)

  local SW = math.min(30, math.floor(W * 0.45))
  local mapW, mapH = W - SW - 1, H - 1
  local sx = mapW + 2

  -- harita merkezi
  local center
  if sw then
    local L = sw:member("leader")
    if L and L.pos then center = L.pos elseif sw.origin then center = sw.origin end
  end
  if not center then
    for _, m in pairs(ctl.members) do if m.pos then center = m.pos; break end end
  end
  center = center or { x = 0, y = 64, z = 0 }
  if P.follow or not P.y then P.y = center.y end
  local cx, cz = center.x + P.panX, center.z + P.panZ

  -- turtle'lar
  local occ = {}
  for _, m in pairs(ctl.members) do
    if m.pos and m.pos.y == P.y then
      local c = m.slot and SLOT_CHAR[m.slot] or "?"
      local fg = U.online(m) and colors.white or colors.red
      if m.swarm and sw and m.swarm == sw.name and sw.busy[m.slot or ""] then fg = colors.yellow end
      occ[m.pos.x .. "," .. m.pos.z] = { c = c, fg = fg }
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
  if not sw then
    text(sx, y, "Suru yok. [+] ile olustur.", colors.white, SW)
  else
    text(sx, y, "Suru: " .. sw.name, colors.yellow, SW); y = y + 1
    text(sx, y, "Durum: " .. sw.state, STATE_COLOR[sw.state] or colors.white, SW); y = y + 1
    text(sx, y, ("s=%d d=%d %s"):format(sw.s, sw.d, U.dirName(sw.heading)), colors.lightGray, SW); y = y + 1
    text(sx, y, "Bas: " .. (sw.origin and U.key(sw.origin) or "(lider konumu)"), colors.lightGray, SW); y = y + 1
    local on, tot = sw:onlineCount()
    text(sx, y, ("Uye: %d/%d  Rota: %d"):format(on, tot, sw.cfg.length), colors.lightGray, SW); y = y + 1
    y = y + 1
    local bx = btn(sx, y, "DEPLOY", colors.yellow, function() ctl.action(sw, "deploy") end)
    bx = btn(bx, y, "START", colors.lime, function() ctl.action(sw, "start") end)
    btn(bx, y, "PAUSE", colors.orange, function() ctl.action(sw, "pause") end)
    y = y + 2
    bx = btn(sx, y, "RECALL", colors.magenta, function() ctl.action(sw, "recall") end)
    bx = btn(bx, y, "STOP", colors.red, function() ctl.action(sw, "stop") end)
    btn(bx, y, "FILL", colors.cyan, function() ctl.fill(sw) end)
    y = y + 2

    for _, slot in ipairs({ "leader", "L1", "L2", "L3", "R1", "R2", "R3", "M", "S1", "S2" }) do
      if y >= H then break end
      local m = sw:member(slot)
      local line, col
      if not m then
        line, col = ("%-6s --"):format(slot), colors.gray
      else
        local busy = sw.busy[slot] and "*" or " "
        line = ("%-6s%s#%-3d F%-6s %s"):format(slot, busy, m.id, tostring(m.fuel or "?"), tostring(m.state or "?"))
        col = U.online(m) and (sw.busy[slot] and colors.yellow or colors.lime) or colors.red
        if m.full then col = colors.orange end
      end
      text(sx, y, line, col, SW); y = y + 1
    end
    y = y + 1
    if y < H then
      local act = 0
      for _ in pairs(sw.ops) do act = act + 1 end
      text(sx, y, ("Damar:%d Kuyruk:%d Atla:%d"):format(act, #sw.queue, sw.stats.skipped), colors.white, SW); y = y + 1
    end
    if y < H then text(sx, y, ("Toplam damar:%d Adim:%d"):format(sw.stats.veins, sw.stats.steps), colors.white, SW); y = y + 1 end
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

  -- loglar
  local remain = H - y + 1
  if remain > 0 then
    local logs = ctl.logs
    local start = math.max(1, #logs - remain + 1)
    for i = start, #logs do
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
