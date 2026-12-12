-- Minimal CC:Tweaked simulator for hivemind testing
-- Kullanim (bilgisayarda, oyun disinda): lua5.4 hivemind/tools/sim.lua [kaynak_dizin] [sim_dizin] [sure_sn]
local SRC = arg[1] or "hivemind"
local SIMDIR = arg[2] or "/tmp/hmsim"
local MAXTIME = tonumber(arg[3] or "1500")
os.execute("rm -rf " .. SIMDIR .. " && mkdir -p " .. SIMDIR)

local NOW = 0          -- virtual seconds
local computers = {}
local delayed = {}     -- {t=, cid=, ev={}}
local function later(dt, cid, ev) delayed[#delayed + 1] = { t = NOW + dt, cid = cid, ev = ev } end

------------------------------------------------------------ world
local World = { blocks = {}, turtles = {} }
local function K(x, y, z) return x .. "," .. y .. "," .. z end
math.randomseed(42)
local oreCells = {}
local function gen(x, y, z)
  if y <= -60 then return "minecraft:bedrock" end
  if y >= 70 then return "minecraft:air" end
  local h = (x * 73856093 ~ y * 19349663 ~ z * 83492791) % 10
  if h == 0 then return "minecraft:andesite" elseif h == 1 then return "minecraft:gravel" elseif h == 2 then return "minecraft:dirt" end
  return "minecraft:stone"
end
function World.get(x, y, z)
  local k = K(x, y, z)
  local b = World.blocks[k]
  if b == nil then b = gen(x, y, z); World.blocks[k] = b end
  return b
end
function World.set(x, y, z, n) World.blocks[K(x, y, z)] = n end
-- base room: x 0..12, y 60..61, z 0..3 air
for x = -6, 26 do for y = 60, 62 do for z = -1, 4 do World.set(x, y, z, "minecraft:air") end end end
-- ore veins scattered along route north of origin (z negative), y=40
local ORE = { "minecraft:iron_ore", "minecraft:diamond_ore", "minecraft:coal_ore", "minecraft:deepslate_gold_ore", "minecraft:redstone_ore" }
for i = 1, 40 do
  local cx, cy, cz = math.random(-4, 16), math.random(37, 43), -math.random(5, 70)
  local name = ORE[math.random(#ORE)]
  for j = 1, math.random(2, 7) do
    local x, y, z = cx + math.random(-1, 1), cy + math.random(-1, 1), cz + math.random(-1, 1)
    World.set(x, y, z, name); oreCells[K(x, y, z)] = name
  end
end
-- panelden eklenecek yeni focus blok (amethyst_block) surunun rotasinin yaninda
for _, c in ipairs({ { 2, 39, -30 }, { 2, 40, -30 }, { 1, 40, -30 } }) do World.set(c[1], c[2], c[3], "minecraft:amethyst_block") end
-- solo rotasinin yaninda sabit bir test damari
for _, c in ipairs({ { 15, 43, -12 }, { 16, 43, -12 }, { 16, 44, -12 }, { 16, 44, -13 } }) do
  World.set(c[1], c[2], c[3], "minecraft:diamond_ore"); oreCells[K(c[1], c[2], c[3])] = "minecraft:diamond_ore"
end
-- karakol sunucusu: dock (20,60,2) dogu; bosaltma noktasi (21,60,1) altinda chest_1,
-- yakit noktasi (22,60,1) ustunde chest_2 (6 stak komur); chest_3, chest_4 genel depo
World.inv = {}
local function chestAt(x, y, z) World.set(x, y, z, "minecraft:chest"); World.inv[K(x, y, z)] = {}; return K(x, y, z) end
local WIRED = {
  ["minecraft:chest_1"] = chestAt(21, 59, 1),
  ["minecraft:chest_2"] = chestAt(22, 61, 1),
  ["minecraft:chest_3"] = chestAt(30, 50, -8),
  ["minecraft:chest_4"] = chestAt(31, 50, -8),
}
for i = 1, 20 do World.inv[WIRED["minecraft:chest_2"]][i] = { name = "minecraft:coal", count = 64 } end
-- sandiga esya ekle (birlestir, 27 slot); eklenen miktari dondur
local function invInsert(chest, name, n)
  local moved = 0
  for i = 1, 27 do
    local st = chest[i]
    if st and st.name == name and st.count < 64 then
      local a = math.min(64 - st.count, n - moved); st.count = st.count + a; moved = moved + a
    end
    if moved >= n then return moved end
  end
  for i = 1, 27 do
    if not chest[i] then local a = math.min(64, n - moved); chest[i] = { name = name, count = a }; moved = moved + a end
    if moved >= n then return moved end
  end
  return moved
end
-- Chunk yukleme: sabit yuklu bolge (us, karakol, solo sahasi) + her loader turtle'in cevresi (yaricap 1)
-- SIM_SCEN=turn: sabit yuklu bolge sadece karakolun cevresi; disarida sadece loaderlar yukler
local TURN = os.getenv("SIM_SCEN") == "turn"
function CHUNK_LOADED(x, z)
  local cx, cz = math.floor(x / 16), math.floor(z / 16)
  if TURN then
    if cx >= -1 and cx <= 1 and cz >= -1 and cz <= 0 then return true end
  elseif cx >= -1 and cx <= 3 and cz >= -3 and cz <= 1 then return true end
  for _, c in pairs(computers) do
    if c.turtle and c.kind == "loader" and not c.dead then
      local lx, lz = math.floor(c.pos.x / 16), math.floor(c.pos.z / 16)
      if math.abs(lx - cx) <= 1 and math.abs(lz - cz) <= 1 then return true end
    end
  end
  return false
end
local function occupied(x, y, z)
  for _, c in pairs(computers) do
    if c.turtle and c.pos.x == x and c.pos.y == y and c.pos.z == z then return c end
  end
end
local PASS = { ["minecraft:air"] = true, ["minecraft:water"] = true, ["minecraft:lava"] = true }

------------------------------------------------------------ helpers
local function deepcopy(t)
  if type(t) ~= "table" then return t end
  local r = {}
  for k, v in pairs(t) do r[k] = deepcopy(v) end
  return r
end

local function serialize(v, indent)
  local t = type(v)
  if t == "table" then
    local parts = {}
    for k, val in pairs(v) do
      local ks = type(k) == "string" and string.format("[%q]", k) or "[" .. tostring(k) .. "]"
      parts[#parts + 1] = ks .. "=" .. serialize(val)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif t == "string" then return string.format("%q", v)
  elseif t == "number" then
    if v == math.huge then return "math.huge" end
    if math.type and math.type(v) == "integer" then return tostring(v) end
    return string.format("%.17g", v)
  else return tostring(v) end
end
local function unserialize(s)
  local f = load("return " .. s, "unser", "t", { math = math })
  if not f then return nil end
  local ok, r = pcall(f)
  return ok and r or nil
end

local colors = {}
do
  local names = { "white", "orange", "magenta", "lightBlue", "yellow", "lime", "pink", "gray", "lightGray", "cyan", "purple", "blue", "brown", "green", "red", "black" }
  for i, n in ipairs(names) do colors[n] = 2 ^ (i - 1) end
  colors.toBlit = function(c) return string.format("%x", math.floor(math.log(c, 2))) end
end

------------------------------------------------------------ computer
local nextId = 1
local QUIET = { }
local function makeComputer(opts)
  local c = { id = nextId, label = opts.label, events = {}, files = SIMDIR .. "/c" .. nextId, turtle = opts.turtle,
    pos = opts.pos, dir = opts.dir or 0, fuel = opts.fuel or 5000, inv = {}, sel = 1, kind = opts.kind,
    modemOpen = false, script = opts.script or {}, log = {} }
  nextId = nextId + 1
  os.execute("mkdir -p " .. c.files)
  for i = 1, 16 do c.inv[i] = nil end
  if opts.items then for i, it in pairs(opts.items) do c.inv[i] = { name = it[1], count = it[2] } end end
  computers[c.id] = c

  local env = {}
  for _, k in ipairs({ "pairs", "ipairs", "type", "tostring", "tonumber", "pcall", "error", "select", "next",
    "setmetatable", "getmetatable", "rawget", "rawset", "assert", "unpack", "xpcall", "load" }) do env[k] = _G[k] end
  env.math, env.string, env.table, env.coroutine = math, string, table, coroutine
  env.colors, env.colours = colors, colors
  env.keys = { backspace = 14, tab = 15, enter = 28, numPadEnter = 156, up = 200, down = 208, left = 203, right = 205,
    pageUp = 201, pageDown = 209, q = 16, c = 46, l = 38, m = 50, x = 45, z = 44 }
  env._G = env

  local function out(...)
    local t = {}
    for i = 1, select("#", ...) do t[#t + 1] = tostring(select(i, ...)) end
    local line = string.format("[%7.2f] #%d %s", NOW, c.id, table.concat(t, " "))
    c.log[#c.log + 1] = line
    if opts.verbose then print(line) end
  end
  env.print = out
  env.printError = function(...) out("ERR", ...); print(string.format("[%7.2f] #%d ERROR:", NOW, c.id), ...) end
  env.write = function(s) end
  env.term = setmetatable({}, { __index = function() return function() return 1, 1 end end })
  env.term.getSize = function() return 51, 19 end

  -- os
  local timerId = 0
  local cos = {}
  cos.pullEventRaw = function(f) return coroutine.yield(f) end
  cos.pullEvent = function(f)
    local ev = table.pack(coroutine.yield(f))
    if ev[1] == "terminate" then error("Terminated", 0) end
    return table.unpack(ev, 1, ev.n)
  end
  cos.queueEvent = function(...) table.insert(c.events, table.pack(...)) end
  cos.startTimer = function(t) timerId = timerId + 1; later(math.max(t, 0.05), c.id, { "timer", timerId, n = 2 }); return timerId end
  cos.sleep = function(t)
    local id = cos.startTimer(t)
    repeat local _, i = cos.pullEvent("timer") until i == id
  end
  cos.epoch = function() return math.floor(NOW * 1000) end
  cos.clock = function() return NOW end
  -- oyun ici saat: 1 gun = 1200 sn (20 dk), sim 06:00'da baslar
  cos.time = function() return (6 + NOW / 50) % 24 end
  cos.day = function() return 1 + math.floor((NOW + 300) / 1200) end
  cos.date = function() return string.format("%07.2f", NOW) end
  cos.getComputerID = function() return c.id end
  cos.getComputerLabel = function() return c.label end
  cos.setComputerLabel = function(l) c.label = l end
  cos.reboot = function() error("reboot", 0) end
  env.os = cos
  env.sleep = cos.sleep

  -- fs (real dir)
  local function rp(p) return c.files .. "/" .. p:gsub("^/", "") end
  local fsapi = {}
  fsapi.exists = function(p) local f = io.open(rp(p), "r"); if f then f:close(); return true end; return os.execute("test -e '" .. rp(p) .. "'") == true end
  fsapi.makeDir = function(p) os.execute("mkdir -p '" .. rp(p) .. "'") end
  fsapi.delete = function(p) os.execute("rm -rf '" .. rp(p) .. "'") end
  fsapi.combine = function(a, b) return (a .. "/" .. b):gsub("//", "/") end
  fsapi.list = function(p)
    local r = {}
    if SIM_LISTDIR then return SIM_LISTDIR(rp(p)) end   -- io.popen olmayan Lua'lar icin (calistirici saglar)
    local h = io.popen("ls -1 '" .. rp(p) .. "' 2>/dev/null")
    for l in h:lines() do r[#r + 1] = l end
    h:close()
    return r
  end
  -- disk kotasi: SIM_DISK=bayt (sadece kontrolcu) -> doluyken yazma "Out of space" hatasi verir
  local quota = opts.diskQuota
  local function used()
    local h = io.popen("du -sb '" .. c.files .. "' 2>/dev/null")
    local n = tonumber((h:read("a") or ""):match("^(%d+)")) or 0
    h:close()
    return n
  end
  fsapi.getFreeSpace = function()
    if quota then return math.max(0, quota - used()) end
    return opts.freeSpace or 1000000
  end
  fsapi.getSize = function(p) local f = io.open(rp(p), "rb"); if not f then error("no such file", 0) end; local n = f:seek("end"); f:close(); return n end
  fsapi.move = function(a, b) os.execute("mv '" .. rp(a) .. "' '" .. rp(b) .. "'") end
  fsapi.isDir = function(p) return os.execute("test -d '" .. rp(p) .. "'") == true end
  fsapi.getDir = function(p) return p:match("^(.*)/[^/]*$") or "" end
  fsapi.open = function(p, mode)
    if mode == "w" or mode == "a" then os.execute("mkdir -p '" .. rp(fsapi.getDir(p)) .. "'") end
    local f = io.open(rp(p), mode)
    if not f then return nil end
    local function chk(n) if quota and used() + n > quota then error("Out of space", 0) end end
    return {
      write = function(s) chk(#s); f:write(s); f:flush() end,
      writeLine = function(s) chk(#s + 1); f:write(s, "\n"); f:flush() end,
      readAll = function() return f:read("a") end,
      readLine = function() return f:read("l") end,
      close = function() f:close() end,
    }
  end
  env.fs = fsapi

  env.textutils = { serialize = serialize, unserialize = unserialize, formatTime = function(t, h24)
    local h, m = math.floor(t), math.floor((t % 1) * 60)
    if h24 then return string.format("%d:%02d", h, m) end
    return string.format("%d:%02d %s", (h + 11) % 12 + 1, m, h < 12 and "AM" or "PM")
  end }

  -- peripherals
  -- Monitor: ekrani bir tamponda tutar (SIM_MON=GxY ile boyut; ekran goruntusu: dumpScreen)
  local MW, MH = 100, 50
  if opts.pocket then MW, MH = 26, 20
  elseif os.getenv("SIM_MON") then MW, MH = os.getenv("SIM_MON"):match("(%d+)x(%d+)"); MW, MH = tonumber(MW), tonumber(MH) end
  local scr = { ch = {}, fg = {}, bg = {}, x = 1, y = 1, f = "0", b = "f" }
  local function hx(col) return string.format("%x", math.floor(math.log(col, 2) + 0.5)) end
  local function clr(y) scr.ch[y], scr.fg[y], scr.bg[y] = {}, {}, {}; for x = 1, MW do scr.ch[y][x], scr.fg[y][x], scr.bg[y][x] = " ", scr.f, scr.b end end
  for y = 1, MH do clr(y) end
  local function put(s, f, b)
    for i = 1, #s do
      local x = scr.x + i - 1
      if scr.y >= 1 and scr.y <= MH and x >= 1 and x <= MW then
        scr.ch[scr.y][x], scr.fg[scr.y][x], scr.bg[scr.y][x] = s:sub(i, i), f and f:sub(i, i) or scr.f, b and b:sub(i, i) or scr.b
      end
    end
    scr.x = scr.x + #s
  end
  local monitor = {
    getSize = function() return MW, MH end,
    setTextScale = function() end,
    clear = function() for y = 1, MH do clr(y) end end,
    clearLine = function() if scr.y >= 1 and scr.y <= MH then clr(scr.y) end end,
    setCursorPos = function(x, y) scr.x, scr.y = x, y end,
    setBackgroundColor = function(col) assert(type(col) == "number"); scr.b = hx(col) end,
    setTextColor = function(col) assert(type(col) == "number", "bad color"); scr.f = hx(col) end,
    write = function(s) assert(type(s) == "string"); put(s) end,
    blit = function(a, b, cc)
      assert(#a == #b and #b == #cc, "blit len mismatch " .. #a .. " " .. #b .. " " .. #cc)
      assert(not b:find("[^0-9a-f]") and not cc:find("[^0-9a-f]"), "bad blit chars")
      put(a, b, cc)
    end,
  }
  c.screen, c.screenW, c.screenH = scr, MW, MH
  if opts.pocket then
    -- cep bilgisayari: ekran tamponu terminalin kendisi (26x20, gelismis)
    local t = {}
    for k, v in pairs(monitor) do t[k] = v end
    t.isColor = function() return true end
    t.isColour = t.isColor
    t.setCursorBlink = function() end
    t.getCursorPos = function() return scr.x, scr.y end
    t.setTextColour, t.setBackgroundColour = t.setTextColor, t.setBackgroundColor
    t.scroll = function() end
    env.term = t
  end
  local periph = {}
  local sides = {}
  if c.turtle then
    sides.right = "modem"
    if c.kind == "loader" then sides.left = "chunky" end
  elseif opts.pocket then
    sides.back = "modem"
  else
    sides.top = "modem"
    if opts.monitor then sides.left = "monitor" end
  end
  local wired = opts.wired or {}
  local function invObj(key)
    local chest = World.inv[key]
    return {
      size = function() return 27 end,
      list = function() local r = {} for i = 1, 27 do if chest[i] then r[i] = { name = chest[i].name, count = chest[i].count } end end return r end,
      getItemDetail = function(i) local st = chest[i]; return st and { name = st.name, count = st.count } end,
      pushItems = function(to, slot, limit)
        local st = chest[slot]
        if not st or not wired[to] then return 0 end
        local n = invInsert(World.inv[wired[to]], st.name, math.min(limit or st.count, st.count))
        st.count = st.count - n
        if st.count == 0 then chest[slot] = nil end
        return n
      end,
    }
  end
  periph.getNames = function() local r = {} for s in pairs(sides) do r[#r + 1] = s end for n in pairs(wired) do r[#r + 1] = n end return r end
  periph.getType = function(s)
    if c.turtle and (s == "top" or s == "bottom" or s == "front") then
      local x, y, z = c.pos.x, c.pos.y, c.pos.z
      if s == "top" then y = y + 1 elseif s == "bottom" then y = y - 1
      else local v = ({ [0] = { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 } })[c.dir]; x, z = x + v[1], z + v[2] end
      if World.inv[K(x, y, z)] then return "minecraft:chest", "inventory" end
    end
    if wired[s] then return "minecraft:chest", "inventory" end
    return sides[s]
  end
  periph.hasType = function(s, t) return periph.getType(s) == t end
  periph.wrap = function(s)
    if wired[s] then return invObj(wired[s]) end
    if sides[s] == "modem" then return { isWireless = function() return true end } end
    if sides[s] == "monitor" then return monitor end
  end
  periph.getName = function(p) for s, t in pairs(sides) do if p == periph.wrap(s) or (t == "modem") then return s end end end
  periph.find = function(t, filt)
    for s, tt in pairs(sides) do if tt == t then local p = periph.wrap(s); if not filt or filt(s, p) then return p end end end
    return nil
  end
  env.peripheral = periph

  -- rednet
  local rednet = {}
  rednet.open = function() c.modemOpen = true end
  rednet.send = function(id, msg, proto)
    if opts.pocket then World.pocketSent = World.pocketSent or {}; local k = tostring(proto) .. "->" .. (computers[id] and (computers[id].turtle and "turtle" or (computers[id].label or "?")) or "?"); World.pocketSent[k] = (World.pocketSent[k] or 0) + 1 end
    local t = computers[id]
    if t and t.modemOpen then later(0.01, id, { "rednet_message", c.id, deepcopy(msg), proto, n = 4 }) end
    return true
  end
  rednet.broadcast = function(msg, proto)
    if opts.pocket then World.pocketSent = World.pocketSent or {}; local k = tostring(proto) .. "->broadcast"; World.pocketSent[k] = (World.pocketSent[k] or 0) + 1 end
    for id, t in pairs(computers) do if id ~= c.id and t.modemOpen then later(0.01, id, { "rednet_message", c.id, deepcopy(msg), proto, n = 4 }) end end
  end
  rednet.receive = function(proto, timeout)
    local tid = timeout and cos.startTimer(timeout)
    while true do
      local ev = table.pack(cos.pullEvent())
      if ev[1] == "rednet_message" and (proto == nil or ev[4] == proto) then return ev[2], ev[3], ev[4] end
      if ev[1] == "timer" and ev[2] == tid then return nil end
    end
  end
  c.hosts = {}
  rednet.host = function(proto, name) c.hosts[proto] = name end
  rednet.unhost = function(proto) c.hosts[proto] = nil end
  rednet.isOpen = function() return c.modemOpen end
  rednet.lookup = function(proto, name)
    cos.sleep(0.1)
    for id, t in pairs(computers) do if t.hosts and t.hosts[proto] == name then return id end end
  end
  env.rednet = rednet

  env.gps = { locate = function() cos.sleep(0.05); if c.pos then return c.pos.x, c.pos.y, c.pos.z end return 0, 70, 0 end }

  -- parallel
  local function runParallel(any, ...)
    local fns = { ... }
    local cs = {}
    for i, f in ipairs(fns) do cs[i] = { co = coroutine.create(f) } end
    local ev = { n = 0 }
    while true do
      for _, t in ipairs(cs) do
        if not t.dead and (t.filter == nil or t.filter == ev[1] or ev[1] == "terminate") then
          local ok, f = coroutine.resume(t.co, table.unpack(ev, 1, ev.n))
          if not ok then error(f, 0) end
          if coroutine.status(t.co) == "dead" then t.dead = true; if any then return end else t.filter = f end
        end
      end
      local alive = false
      for _, t in ipairs(cs) do if not t.dead then alive = true end end
      if not alive then return end
      ev = table.pack(coroutine.yield())
    end
  end
  env.parallel = { waitForAny = function(...) return runParallel(true, ...) end, waitForAll = function(...) return runParallel(false, ...) end }

  -- read() for controller shell
  env.read = function()
    while true do
      local s = c.script[1]
      if s and s[1] <= NOW then table.remove(c.script, 1); out("> " .. s[2]); return s[2] end
      cos.sleep(0.5)
    end
  end

  -- turtle api
  if c.turtle then
    local T = {}
    local function wait() cos.sleep(0.05) end
    local function front(m)
      if m == "u" then return c.pos.x, c.pos.y + 1, c.pos.z end
      if m == "d" then return c.pos.x, c.pos.y - 1, c.pos.z end
      if m == "b" then local v = ({ [0] = { 0, 1 }, { -1, 0 }, { 0, -1 }, { 1, 0 } })[c.dir]; return c.pos.x + v[1], c.pos.y, c.pos.z + v[2] end
      local v = ({ [0] = { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 } })[c.dir]
      return c.pos.x + v[1], c.pos.y, c.pos.z + v[2]
    end
    local function move(m)
      wait()
      if c.fuel <= 0 then return false, "Out of fuel" end
      local x, y, z = front(m)
      if not PASS[World.get(x, y, z)] then return false, "Movement obstructed" end
      if occupied(x, y, z) then return false, "Movement obstructed" end
      if not CHUNK_LOADED(x, z) then
        World.unloadedHits = (World.unloadedHits or 0) + 1
        return false, "Cannot leave loaded world"
      end
      c.pos = { x = x, y = y, z = z }
      c.fuel = c.fuel - 1
      return true
    end
    -- CC:Tweaked gibi: secili slottan baslayip sarmal sekilde yerlestir
    local function addItem(name, n)
      for k = 0, 15 do
        local i = (c.sel - 1 + k) % 16 + 1
        local it = c.inv[i]
        if not it then c.inv[i] = { name = name, count = math.min(n, 64) }; n = n - math.min(n, 64)
        elseif it.name == name and it.count < 64 then local add = math.min(n, 64 - it.count); it.count = it.count + add; n = n - add end
        if n == 0 then return true end
      end
      World.lostItems = (World.lostItems or 0) + n
      return false
    end
    c.addItem = addItem
    local DROPS = { ["minecraft:stone"] = "minecraft:cobblestone", ["minecraft:amethyst_block"] = "minecraft:amethyst_block", ["minecraft:coal_ore"] = "minecraft:coal", ["minecraft:iron_ore"] = "minecraft:raw_iron",
      ["minecraft:diamond_ore"] = "minecraft:diamond", ["minecraft:deepslate_gold_ore"] = "minecraft:raw_gold", ["minecraft:redstone_ore"] = "minecraft:redstone" }
    local function dig(m)
      wait()
      if c.kind == "loader" then return false, "No tool" end
      local x, y, z = front(m)
      local b = World.get(x, y, z)
      if PASS[b] then return false, "Nothing to dig here" end
      if b == "minecraft:bedrock" or occupied(x, y, z) then return false, "Unbreakable" end
      World.set(x, y, z, "minecraft:air")
      if y == 59 and os.getenv("SIM_FLOORLOG") then print(string.format("[%7.2f] ZEMIN KAZILDI %d,%d,%d by #%d (%s) at %d,%d,%d", NOW, x, y, z, c.id, c.label or "?", c.pos.x, c.pos.y, c.pos.z)) end
      if oreCells[K(x, y, z)] then oreCells[K(x, y, z)] = nil; World.oresMined = (World.oresMined or 0) + 1 end
      addItem(DROPS[b] or b, 1)
      return true
    end
    local function inspect(m)
      wait()
      local x, y, z = front(m)
      if occupied(x, y, z) then return true, { name = "computercraft:turtle_normal" } end
      local b = World.get(x, y, z)
      if b == "minecraft:air" then return false, "No block to inspect" end
      return true, { name = b }
    end
    local function detect(m) local x, y, z = front(m); return not PASS[World.get(x, y, z)] or occupied(x, y, z) ~= nil end
    T.forward = function() return move("f") end
    T.back = function() return move("b") end
    T.up = function() return move("u") end
    T.down = function() return move("d") end
    T.dig = function() return dig("f") end
    T.digUp = function() return dig("u") end
    T.digDown = function() return dig("d") end
    T.inspect = function() return inspect("f") end
    T.inspectUp = function() return inspect("u") end
    T.inspectDown = function() return inspect("d") end
    T.detect = function() return detect("f") end
    T.detectUp = function() return detect("u") end
    T.detectDown = function() return detect("d") end
    T.attack = function() wait(); return false end
    T.attackUp, T.attackDown = T.attack, T.attack
    T.turnLeft = function() wait(); c.dir = (c.dir + 3) % 4; return true end
    T.turnRight = function() wait(); c.dir = (c.dir + 1) % 4; return true end
    T.select = function(i) c.sel = i; return true end
    T.getSelectedSlot = function() return c.sel end
    T.getItemCount = function(i) local it = c.inv[i or c.sel]; return it and it.count or 0 end
    T.getItemSpace = function(i) local it = c.inv[i or c.sel]; return it and (64 - it.count) or 64 end
    T.getItemDetail = function(i) local it = c.inv[i or c.sel]; return it and { name = it.name, count = it.count } or nil end
    T.getFuelLevel = function() return c.fuel end
    T.getFuelLimit = function() return 20000 end
    T.refuel = function(n)
      local it = c.inv[c.sel]
      if not it or (it.name ~= "minecraft:coal" and it.name ~= "minecraft:coal_block") then return false end
      n = n or it.count
      if n == 0 then return true end
      n = math.min(n, it.count)
      c.fuel = c.fuel + n * 80
      it.count = it.count - n
      if it.count == 0 then c.inv[c.sel] = nil end
      return true
    end
    local function drop(m, n)
      wait()
      local it = c.inv[c.sel]
      if not it then return false end
      n = math.min(n or it.count, it.count)
      local x, y, z = front(m)
      local o = occupied(x, y, z)
      local chest = World.inv[K(x, y, z)]
      if o then o.addItem(it.name, n)
      elseif chest then
        n = invInsert(chest, it.name, n)
        World.deposited = World.deposited or {}
        World.deposited[it.name] = (World.deposited[it.name] or 0) + n
        it.count = it.count - n
        if it.count == 0 then c.inv[c.sel] = nil end
        return true
      end
      it.count = it.count - n
      if it.count == 0 then c.inv[c.sel] = nil end
      if not o then World.dropped = World.dropped or {}; World.dropped[it.name] = (World.dropped[it.name] or 0) + n end
      return true
    end
    local function suck(m, n)
      wait()
      local x, y, z = front(m)
      local chest = World.inv[K(x, y, z)]
      if not chest then return false end
      for i, st in pairs(chest) do
        if st and st.count > 0 then
          local take = math.min(n or 64, st.count)
          if not addItem(st.name, take) then return false end
          st.count = st.count - take
          if st.count == 0 then chest[i] = nil end
          return true
        end
      end
      return false
    end
    T.suck = function(n) return suck("f", n) end
    T.suckUp = function(n) return suck("u", n) end
    T.suckDown = function(n) return suck("d", n) end
    T.drop = function(n) return drop("f", n) end
    T.dropUp = function(n) return drop("u", n) end
    T.dropDown = function(n) return drop("d", n) end
    T.placeUp = function() return false end
    T.transferTo = function(slot, n)
      local it = c.inv[c.sel]
      if not it or slot == c.sel then return false end
      local dst = c.inv[slot]
      if dst and dst.name ~= it.name then return false end
      local room = dst and (64 - dst.count) or 64
      n = math.min(n or it.count, it.count, room)
      if n <= 0 then return false end
      if dst then dst.count = dst.count + n else c.inv[slot] = { name = it.name, count = n } end
      it.count = it.count - n
      if it.count == 0 then c.inv[c.sel] = nil end
      return true
    end
    env.turtle = T
  end

  -- require
  local cache = {}
  c.requireCache = cache
  env.require = function(name)
    if cache[name] ~= nil then return cache[name] end
    local path = SRC .. "/" .. name:gsub("%.", "/") .. ".lua"
    local f = assert(loadfile(path, "t", env))
    local r = f()
    cache[name] = r == nil and true or r
    return cache[name]
  end
  env.dofile = function(p) local f = assert(loadfile(rp(p), "t", env)); return f() end

  local mainF
  if opts.cepos then
    -- CepOS: isletim sistemi dosyalari bilgisayarin kendi diskine kopyalanir, boot.lua acilir
    os.execute("mkdir -p '" .. c.files .. "' && rm -rf '" .. c.files .. "/cepos' && cp -r '" .. opts.cepos .. "' '" .. c.files .. "/cepos'")
    env.shell = { getRunningProgram = function() return "cepos/boot.lua" end }
    mainF = assert(loadfile(c.files .. "/cepos/boot.lua", "t", env))
  else
    mainF = assert(loadfile(SRC .. "/" .. opts.program, "t", env))
  end
  c.co = coroutine.create(function() return mainF() end)
  c.filter = nil
  table.insert(c.events, { n = 0 })
  c.env = env
  return c
end

------------------------------------------------------------ setup
local script = {
  { 1, "block add *granite good" },
  { 4, "outposts" },
  -- solo: tek miner, otomatik kazi (terminalden)
  { 5, "solo kazmaci 3" },
  { 6.5, "set kazmaci length 6" },
  { 6.7, "attach kazmaci base" },
  { 7, "baslat kazmaci" },
  -- suru: kalan turtle'lar 2 gruba bolunur; panelden BASLAT
  { 8, "autoswarm alpha 2" },
  { 8.5, "attach alpha base" },
  { 10, "set alpha length 12" },
  { 15, "units" },
  { 20, "blocks" },
  { 20.5, "info alpha" },
  { 400, "auto" },
  { 401, "alerts" },
  { 900, "durdur kazmaci" },
  { 1450, "auto" },
  { 1451, "score" },
  { 1452, "score all" },
  { 1453, "alerts" },
}
-- monitore dokunma senaryosu: {zaman, dugme etiketi} ("#n" = n. eslesme)
TOUCHES = {}
local function touchSeq(t0, labels) for i, l in ipairs(labels) do TOUCHES[#TOUCHES + 1] = { t0 + i * 0.3, l } end end
-- 1) panelden yeni focus blok: amethyst_block, simge $, renk purple
touchSeq(2, { "MENU", "BLOK LISTELERI", "+ YENI BLOK", "(dokun ve yaz)", "a", "m", "e", "t", "h", "y", "s", "t", "_", "b", "l", "o", "c", "k", "TAMAM",
  "SEC#1", "$", "SEC#2", "purple", "EKLE", "GERI" })
-- 2) suru ayari panelden: rota uzunlugu 40, sonra BASLAT (otomatik kazi)
touchSeq(12, { "alpha", "AYAR", "Rota uzunlugu", "TEMIZLE", "1", "2", "TAMAM", "GERI", "BASLAT", "EVET" })
-- 3) 3B goruntuleyici
touchSeq(150, { "KAPAT", "MENU", "3D GORUNUM", ">>", "UST", "YAKIN", "UZAK", ">", "^", "XRAY", "DETAY", "LIDER", "MERKEZ",
  "MOD:ORBIT", "ILERI", "BAK^", "MOD:YURU", "KAPAT" })
-- 4) elle kontrol menusu kilitli mi (otomatik acik), menuler aciliyor mu
touchSeq(170, { "KAPAT", "alpha", "ELLE", "GERI", "MENU", "TURTLE'LAR", "GERI", "MENU", "UYARILAR", "GERI", "MENU", "SKOR TABLOSU", "KAPAT" })
-- 5) suruyu DURDUR: karakola doner, sefer raporu acilir
touchSeq(700, { "KAPAT", "alpha", "DURDUR", "EVET" })
SCREENS = { 30, 152, 160, 170.5, 171, 400, 701, 702, 1000, 1200, 1499 }
-- elle kontrol menusu (otomatik kapaliyken) ve uyarilar sayfasi
touchSeq(950, { "KAPAT", "alpha", "BASLAT", "EVET" })
SCREENS[#SCREENS + 1] = 1050
SCREENS[#SCREENS + 1] = 1100
touchSeq(1060, { "KAPAT", "alpha", "UYARI" })
SCREENS[#SCREENS + 1] = 1062
touchSeq(1063, { "alpha-g2/L3" })
SCREENS[#SCREENS + 1] = 1065
touchSeq(1066, { "HARITADA GOSTER" })
SCREENS[#SCREENS + 1] = 1068
touchSeq(1300, { "KAPAT", "kazmaci", "ELLE" })
touchSeq(1310, { "GERI", "MENU", "TURTLE'LAR" })
touchSeq(1320, { "GERI" })
SCREENS[#SCREENS + 1] = 1305
SCREENS[#SCREENS + 1] = 1315
table.sort(SCREENS)
-- SIM_SCEN=veins: suru elle cevher sahasindan gecer (damar kazma testi). SIM_ARMS: grup basina damar kolu
if os.getenv("SIM_SCEN") == "veins" then
  local arms = os.getenv("SIM_ARMS") or "6"
  script = {
    { 8, "autoswarm alpha 2" },
    { 8.5, "attach alpha base" },
    { 9, "set alpha origin 6 39 -2" },
    { 9.5, "set alpha heading north" },
    { 10, "set alpha length 60" },
    { 10.2, "set alpha-g1 veinArms " .. arms },
    { 10.4, "set alpha-g2 veinArms " .. arms },
    { 11, "start alpha" },
  }
  TOUCHES, SCREENS = {}, {}
  NO_EVENTS = true
end
-- SIM_SCEN=turn: tek loaderli (sadece M) grup otomatik kazida serit sonunda U donusu yapar.
-- Yuklu olmayan chunk'taki turtle donar (oyundaki gibi); SIM_SPREAD: kollar arasi mesafe
if TURN then
  script = {
    { 8, "group g1" },
    { 8.2, "assign g1 leader 3" }, { 8.3, "assign g1 L1 4" }, { 8.4, "assign g1 L2 5" }, { 8.5, "assign g1 L3 6" },
    { 8.6, "assign g1 R1 7" }, { 8.7, "assign g1 R2 8" }, { 8.8, "assign g1 R3 9" }, { 8.9, "assign g1 M 13" },
    { 9, "attach g1 base" },
    { 9.5, "set g1 length " .. (os.getenv("SIM_LEN") or "40") },
    { 9.7, "set g1 spread " .. (os.getenv("SIM_SPREAD") or "1") },
    { 10, "baslat g1" },
  }
  TOUCHES, SCREENS = {}, {}
  NO_EVENTS = true
end
local ctl = makeComputer({ program = "controller.lua", label = "ctl", script = script, monitor = true, verbose = true,
  diskQuota = tonumber(os.getenv("SIM_DISK") or "") })
local station = makeComputer({ program = "station.lua", label = "karakol", wired = WIRED, verbose = true, script = {
  { 0.5, "name base" }, { 0.7, "dock 20 60 2" }, { 0.9, "dir east" },
  { 1.1, "point add deposit 21 60 1 down minecraft:chest_1" },
  { 1.3, "point add fuel 22 60 1 up 2" },   -- numarayla (chests listesi)
  { 1.5, "point add fuel 20 61 2 up minecraft:chest_3" },  -- dock bitisigi: reddedilmeli
  { 1.7, "chests" },
  { 600, "status" },
} })
-- cep bilgisayari (pocket): madenci takip (salt okunur); turtle'lardan sonra olusturulur (id'ler degismesin)
local pocket
-- {zaman, etiket}: etiket ekranda aranir ("#n" = n. eslesme, "@x,y" = koordinat, "drag:x,y>x2,y2")
POCKET_TOUCHES, POCKET_SCREENS = {}, {}
local CEPOS_DIR = SRC .. "/../cepos"   -- cep bilgisayari isletim sistemi
local function pseq(t0, list, which) for i, l in ipairs(list) do POCKET_TOUCHES[#POCKET_TOUCHES + 1] = { t0 + i * 0.6, l, which } end end
local function pshot(t, tag, which) POCKET_SCREENS[#POCKET_SCREENS + 1] = { t, tag, which } end
-- CepOS senaryosu: harita, hedef, pusula, konum ekleme, madenci takip, depo, sistem
pshot(3, "01_home_ariyor")
pseq(25, { "1 HARITA" })
pshot(32, "02_harita_ben")
pseq(33, { "HEDEF" })
pshot(35, "03_hedef_sec")
pseq(36, { "#4 " })
pshot(38, "04_harita_hedef")
pseq(39, { "YOL" })
pshot(41, "05_pusula")
-- 42-46 arasi pocket doguya yurur (POCKET_EVENTS): ok yurume yonune gore doner
pshot(48, "06_pusula_yururken")
pseq(49, { " HARITA ", "x1" })
pshot(52, "07_harita_x2")
pseq(53, { "x2", "drag:13,10>18,10" })
pshot(56, "08_harita_kaydir")
pseq(57, { "@6,10" })
pshot(58.5, "09_harita_hucre")
pseq(59, { "+KONUM", "type:Kamp" })
pshot(61, "10_konum_formu")
pseq(61.2, { " KAYDET " })
pshot(63, "11_harita_konum_hedef")
pseq(64, { "<", "3 KONUMLAR" })
pshot(66, "12_konumlar")
pseq(67, { "Kamp" })
pshot(69, "13_konum_ayrinti")
pseq(70, { "<", "<" })
-- madenci takipten haritaya
pseq(300, { "4 MADENCI", "alpha" })
pshot(303, "14_ekip_alpha")
pseq(304, { "HARITADA GOSTER" })
pshot(307, "15_harita_ekipten")
pseq(308, { "@14,10" })
pshot(310, "16_turtle_haritadan")
pseq(311, { "<" })
pshot(313, "17_geri_madenci")
-- kayip turtle (#12, 1000-1180 arasi sinyal yok) -> yol tarifi -> harita
pseq(1070, { "<", "4 MADENCI", " LISTE ", "#12 " })
pshot(1075, "18_turtle_kayip")
pseq(1075.5, { "YOL TARIFI" })
pshot(1077, "19_pusula_kayip")
pseq(1077.5, { " HARITA " })
pshot(1079, "20_harita_kayip")
pseq(1420, { "<", "<", "<", "<", "5 DEPO" })
pshot(1424, "21_depo")
pseq(1425, { "<", "7 SISTEM" })
pshot(1428, "22_sistem")
pseq(1428.5, { "<" })
pshot(1430, "23_home")
-- cevrimdisi: ikinci pocket ilkinin diskiyle acilir, kontrolcu susmusken harita diskten gelmeli
pseq(1441, { "1 HARITA" }, 2)
pshot(1446, "24_cevrimdisi_harita", 2)
local pocket2
POCKET_EVENTS = {
  { 42, function() pocket.pos = { x = 20, y = 60, z = 3 } end },
  { 43.5, function() pocket.pos = { x = 22, y = 60, z = 3 } end },
  { 45, function() pocket.pos = { x = 24, y = 60, z = 2 } end },
  { 1440, function()
    computers[1].frozen = true
    pocket2 = makeComputer({ cepos = CEPOS_DIR, label = "cep2", pocket = true, verbose = true, pos = { x = 18, y = 60, z = 3 } })
    os.execute("cp -r " .. pocket.files .. "/pmap " .. pocket2.files .. "/")
    print(string.format("[%7.2f] OLAY: kontrolcu donduruldu, pocket2 acildi (ayni disk)", NOW))
  end },
  { 1470, function() computers[1].frozen = nil end },
}

local tlist = {}
for i = 0, 9 do
  tlist[#tlist + 1] = makeComputer({ program = "agent.lua", turtle = true, kind = "miner", pos = { x = i * 2 - 4, y = 60, z = 1 }, dir = 0, fuel = 3000,
    items = { [1] = { "minecraft:coal", 32 } } })
end
for i = 0, 3 do
  tlist[#tlist + 1] = makeComputer({ program = "agent.lua", turtle = true, kind = "loader", pos = { x = i * 2 + 1, y = 61, z = 3 }, dir = 2, fuel = 2000 })
end

pocket = makeComputer({ cepos = CEPOS_DIR, label = "cep", pocket = true, verbose = true, pos = { x = 18, y = 60, z = 3 } })

------------------------------------------------------------ kernel
local function runComputer(c)
  local guard = 0
  while #c.events > 0 and not c.dead do
    guard = guard + 1
    if guard > 10000 then error("event storm on #" .. c.id) end
    local ev = table.remove(c.events, 1)
    if c.filter == nil or c.filter == ev[1] or ev[1] == "terminate" then
      local ok, f = coroutine.resume(c.co, table.unpack(ev, 1, ev.n))
      if not ok then
        print(string.format("[%7.2f] #%d CRASH: %s", NOW, c.id, tostring(f)))
        print(debug.traceback(c.co))
        c.dead = true
      elseif coroutine.status(c.co) == "dead" then
        print(string.format("[%7.2f] #%d exited", NOW, c.id)); c.dead = true
      else c.filter = f end
    end
  end
end

local function doTouch(label)
  local P = ctl.requireCache["lib.panel"]
  if not P then print("panel yok"); return end
  local want, nth = label:match("^(.-)#(%d+)$")
  want = want or label; nth = tonumber(nth) or 1
  -- once tam eslesme, sonra icinde gecen
  for pass = 1, 2 do
    local found = 0
    for _, b in ipairs(P.buttons) do
      local l = (b.label or ""):gsub("^%s+", ""):gsub("%s+$", "")
      if l == want or (pass == 2 and #want > 2 and l:find(want, 1, true)) then
        found = found + 1
        if found == nth then
          table.insert(ctl.events, { "monitor_touch", "left", b.x1, b.y, n = 4 })
          print(string.format("[%7.2f] TOUCH '%s'", NOW, label))
          return
        end
      end
    end
  end
  local have = {}
  for _, b in ipairs(P.buttons) do have[#have + 1] = (b.label or ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 14) end
  print(string.format("[%7.2f] TOUCH FAILED '%s' (ekranda yok; var: %s)", NOW, label, table.concat(have, "|"):sub(1, 300)))
end
local function dumpScreen(tag, comp)
  local c = comp or ctl
  local scr = c.screen
  local f = io.open(SIMDIR .. "/screen_" .. tag .. ".txt", "w")
  for y = 1, c.screenH do f:write(table.concat(scr.ch[y]), "\n") end
  f:close()
  local PAL = { ["0"] = "#f0f0f0", ["1"] = "#f2b233", ["2"] = "#e57fd8", ["3"] = "#99b2f2", ["4"] = "#dede6c", ["5"] = "#7fcc19",
    ["6"] = "#f2b2cc", ["7"] = "#4c4c4c", ["8"] = "#999999", ["9"] = "#4c99b2", a = "#b266e5", b = "#3366cc", c = "#7f664c",
    d = "#57a64e", e = "#cc4c4c", f = "#111111" }
  local h = io.open(SIMDIR .. "/screen_" .. tag .. ".html", "w")
  h:write('<html><body style="background:#000;margin:0"><pre style="font:14px/16px monospace;margin:4px">')
  for y = 1, c.screenH do
    for x = 1, c.screenW do
      local ch = scr.ch[y][x]
      ch = (ch == "<" and "&lt;") or (ch == ">" and "&gt;") or (ch == "&" and "&amp;") or ch
      h:write(('<span style="color:%s;background:%s">%s</span>'):format(PAL[scr.fg[y][x]] or "#fff", PAL[scr.bg[y][x]] or "#000", ch))
    end
    h:write("\n")
  end
  h:write("</pre></body></html>")
  h:close()
end
-- Dunya olaylari: bir turtle'i "kaybet" (yuklu olmayan chunk'ta kalmis gibi sinyal kesilir), sonra geri getir
local EVENTS = NO_EVENTS and {} or {
  { 1000, function() local c = computers[12]; c.frozen = true; print(string.format("[%7.2f] OLAY: #12 donduruldu (chunk disi)", NOW)) end },
  { 1180, function() local c = computers[12]; c.frozen = nil; print(string.format("[%7.2f] OLAY: #12 geri geldi", NOW)) end },
}
if not NO_EVENTS then
  for _, e in ipairs(POCKET_EVENTS) do EVENTS[#EVENTS + 1] = e end
  table.sort(EVENTS, function(a, b) return a[1] < b[1] end)
end
local lastReport = 0
local function pocketTouch(label, pocket)
  local scr = pocket.screen
  local function click(x, y, kind)
    table.insert(pocket.events, { kind or "mouse_click", 1, x, y, n = 4 })
  end
  local x1, y1, x2, y2 = label:match("^drag:(%d+),(%d+)>(%d+),(%d+)$")
  if x1 then
    x1, y1, x2, y2 = tonumber(x1), tonumber(y1), tonumber(x2), tonumber(y2)
    click(x1, y1)
    click(x2, y2, "mouse_drag")
    click(x2, y2, "mouse_up")
    print(string.format("[%7.2f] POCKET DRAG %s", NOW, label))
    return
  end
  local typed = label:match("^type:(.*)$")
  if typed then
    for ch in typed:gmatch(".") do table.insert(pocket.events, { "char", ch, n = 2 }) end
    print(string.format("[%7.2f] POCKET TYPE %s", NOW, typed))
    return
  end
  local px, py = label:match("^@(%d+),(%d+)$")
  if px then
    click(tonumber(px), tonumber(py)); click(tonumber(px), tonumber(py), "mouse_up")
    print(string.format("[%7.2f] POCKET TAP %s", NOW, label))
    return
  end
  local want, nth = label:match("^(.-)#(%d)$")
  want = want or label; nth = tonumber(nth) or 1
  local found = 0
  for y = 1, pocket.screenH do
    local line = table.concat(scr.ch[y])
    local x = line:find(want, 1, true)
    if x then
      found = found + 1
      if found == nth then
        click(x, y); click(x, y, "mouse_up")
        print(string.format("[%7.2f] POCKET TOUCH '%s' (%d,%d)", NOW, label, x, y))
        return
      end
    end
  end
  print(string.format("[%7.2f] POCKET TOUCH FAILED '%s'", NOW, label))
end
table.sort(POCKET_SCREENS, function(a, b) return a[1] < b[1] end)
while NOW < MAXTIME do
  while EVENTS[1] and EVENTS[1][1] <= NOW do table.remove(EVENTS, 1)[2]() end
  if TURN then
    for _, c in pairs(computers) do
      if c.turtle and not c.dead then
        local fz = not CHUNK_LOADED(c.pos.x, c.pos.z)
        if fz and not c.frozen then
          World.frozenCount = (World.frozenCount or 0) + 1
          print(string.format("[%7.2f] OLAY: #%d yuklu olmayan chunk'ta kaldi (%d,%d,%d)", NOW, c.id, c.pos.x, c.pos.y, c.pos.z))
        elseif c.frozen and not fz then
          print(string.format("[%7.2f] OLAY: #%d chunk'i yuklendi", NOW, c.id))
        end
        c.frozen = fz or nil
      end
    end
  end
  for _, c in pairs(computers) do if not c.frozen then runComputer(c) end end
  while SCREENS[1] and SCREENS[1] <= NOW do dumpScreen(tostring(table.remove(SCREENS, 1))) end
  while POCKET_SCREENS[1] and POCKET_SCREENS[1][1] <= NOW do
    local e = table.remove(POCKET_SCREENS, 1)
    local comp = e[3] == 2 and pocket2 or pocket
    if comp then dumpScreen("pocket_" .. e[2], comp) end
  end
  while POCKET_TOUCHES[1] and POCKET_TOUCHES[1][1] <= NOW do
    local e = table.remove(POCKET_TOUCHES, 1)
    local comp = e[3] == 2 and pocket2 or pocket
    if comp then pocketTouch(e[2], comp); runComputer(comp) end
  end
  while TOUCHES[1] and TOUCHES[1][1] <= NOW do
    doTouch(table.remove(TOUCHES, 1)[2])
    runComputer(ctl)
    -- panelin yeniden cizmesi icin
  end
  -- advance time
  local tmin
  for _, d in ipairs(delayed) do if not tmin or d.t < tmin then tmin = d.t end end
  if not tmin then print("nothing scheduled"); break end
  NOW = tmin
  local keep = {}
  for _, d in ipairs(delayed) do
    if d.t <= NOW then local c = computers[d.cid]; if c and not c.dead and not (c.frozen and d.ev[1] == "rednet_message") then table.insert(c.events, d.ev) end
    else keep[#keep + 1] = d end
  end
  delayed = keep
  if NOW - lastReport >= (tonumber(os.getenv("SIM_REPORT") or "") or 50) then
    lastReport = NOW
    local line = {}
    for _, t in ipairs(tlist) do line[#line + 1] = string.format("#%d%s(%d,%d,%d)f%d", t.id, t.kind == "loader" and "L" or "", t.pos.x, t.pos.y, t.pos.z, t.fuel) end
    print(string.format("== t=%.0f oresMined=%d %s", NOW, World.oresMined or 0, table.concat(line, " ")))
  end
end

-- 3B goruntuleyiciden ornek kareler (konsola)
do
  local R = ctl.requireCache["lib.render3d"]
  if R then
    local function show(title, cam)
      local co = coroutine.create(function() return R.render(cam, 78, 24, {}, true) end)
      local ok, frame = coroutine.resume(co)
      while coroutine.status(co) ~= "dead" do ok, frame = coroutine.resume(co, "hm_render") end
      print("---- " .. title)
      for _, r in ipairs(frame) do print(r[1]) end
    end
    local cam = R.newCamera({ x = 6, y = 39, z = -1 }, 0)
    show("koridor (normal)", cam)
    -- haritada kalan (kazilmamis) focus/good bloklar
    local Ctl_ore = {}
    local Map = ctl.requireCache["lib.map"]
    local Blocks = ctl.requireCache["lib.blocks"]
    local n, first = 0, nil
    for k, ch in pairs(Map.chunks) do
      for i, id in pairs(ch.cells) do
        if Blocks.find(Map.pal[id]) then n = n + 1; if not first then first = { k, i } end end
      end
    end
    print("haritada kalan focus/good blok:", n)
    -- xray testi icin haritaya birkac cevher yaz
    for _, c in ipairs({ { 6, 39, -12 }, { 7, 39, -12 }, { 7, 40, -12 }, { 2, 41, -20 }, { 10, 38, -6 } }) do
      Map.set(c[1], c[2], c[3], (c[1] == 2) and "redstone_ore" or "diamond_ore")
    end
    cam = R.newCamera({ x = 6, y = 46, z = 8 }, 0); cam.pitch = -0.35; cam.xray = true
    show("xray (yukaridan, rotaya dogru)", cam)
    cam = R.defaultCamera(); cam.res = 1
    show("orbit: harita merkezi", cam)
    R.orbit(cam, math.pi / 2, -0.3)
    show("orbit: 90 derece donmus, daha yukaridan", cam)
  end
end

-- summary
local remaining = 0
for _ in pairs(oreCells) do remaining = remaining + 1 end
do
  local t = {}
  for k, n in pairs(World.pocketSent or {}) do t[#t + 1] = k .. "=" .. n end
  table.sort(t)
  print("cep bilgisayarinin gonderdigi mesajlar:", table.concat(t, " "))
end
print("yuklu olmayan chunk'a girme denemesi:", World.unloadedHits or 0)
if TURN then print("yuklu olmayan chunk'ta donma:", World.frozenCount or 0) end
print("ores mined:", World.oresMined or 0, "remaining in world:", remaining, "lost(overflow):", World.lostItems or 0)
local dl = {}
for n, c in pairs(World.dropped or {}) do dl[#dl + 1] = n:gsub("minecraft:", "") .. "=" .. c end
print("yere atilan:", table.concat(dl, " "))
local dp = {}
for n, c in pairs(World.deposited or {}) do dp[#dp + 1] = n:gsub("minecraft:", "") .. "=" .. c end
print("karakola birakilan:", table.concat(dp, " "))
local function dump(name)
  local t = {}
  for _, st in pairs(World.inv[WIRED[name]]) do t[#t + 1] = st.name:gsub("minecraft:", "") .. "x" .. st.count end
  print(name, table.concat(t, ","))
end
for _, n in ipairs({ "minecraft:chest_1", "minecraft:chest_2", "minecraft:chest_3", "minecraft:chest_4" }) do dump(n) end
-- karakol zemini (dock 20,60,2 -> zemin y=59): dock sutunu disinda kazilan zemin bloklari.
-- Not: sim gps'i x/z'ye +0.5 ekler, turtle'lar konumu bir blok kaymis gorur; dock sutunu
-- dunyada (19,1)'dir.
do
  local holes = {}
  for x = -20, 80 do for z = -40, 40 do
    if not (x == 19 and z == 1) then
      local b = World.blocks[K(x, 59, z)]
      if b == "minecraft:air" and gen(x, 59, z) ~= "minecraft:air" then holes[#holes + 1] = x .. "," .. z end
    end
  end end
  print("karakol zemininde acilan delik (dock haric):", #holes, table.concat(holes, " ", 1, math.min(#holes, 30)))
end
do
  local split = 0
  for _, t in ipairs(tlist) do
    local seen = {}
    for i = 1, 16 do local it = t.inv[i]; if it and it.count < 64 then
      if seen[it.name] then split = split + 1 end
      seen[it.name] = true
    end end
  end
  print("bolunmus yarim yigin (turtle'larda):", split)
end
for _, t in ipairs(tlist) do
  local inv = {}
  for i = 1, 16 do local it = t.inv[i]; if it then inv[#inv + 1] = it.name:gsub("minecraft:", "") .. "x" .. it.count end end
  print(string.format("#%d %s %s pos=%d,%d,%d fuel=%d dead=%s inv=%s", t.id, t.kind, t.label or "", t.pos.x, t.pos.y, t.pos.z, t.fuel, tostring(t.dead), table.concat(inv, ",")))
end
