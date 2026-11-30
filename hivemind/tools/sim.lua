-- Minimal CC:Tweaked simulator for hivemind testing
-- Kullanim (bilgisayarda, oyun disinda): lua5.4 hivemind/tools/sim.lua [kaynak_dizin] [sim_dizin] [sure_sn]
local SRC = arg[1] or "hivemind"
local SIMDIR = arg[2] or "/tmp/hmsim"
local MAXTIME = tonumber(arg[3] or "1500")
os.execute("rm -rf " .. SIMDIR .. " && mkdir -p " .. SIMDIR)

local NOW = 0          -- virtual seconds
local Recipes = dofile(SRC .. "/lib/recipes.lua")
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
-- sandiga esya ekle (birlestir); eklenen miktari dondur
local function maxStack(name) if name:find("turtle_normal") or name:find("_pickaxe") then return 1 end return 64 end
World.invSize = {}
local function invInsert(chest, name, n, toSlot, nbt, size)
  size = size or 27
  local ms, moved = maxStack(name), 0
  local function put(i)
    local st = chest[i]
    local a
    if not st then a = math.min(ms, n - moved); chest[i] = { name = name, count = a, nbt = nbt }
    elseif st.name == name and st.nbt == nbt and st.count < ms then a = math.min(ms - st.count, n - moved); st.count = st.count + a
    else return end
    moved = moved + a
  end
  if toSlot then if toSlot <= size then put(toSlot) end return moved end
  for i = 1, size do if chest[i] then put(i) end if moved >= n then return moved end end
  for i = 1, size do if not chest[i] then put(i) end if moved >= n then return moved end end
  return moved
end
-- uretim/cogalma icin ek envanterler
WIRED["minecraft:chest_5"] = chestAt(23, 61, 0)   -- uretim giris (crafter'in onu)
WIRED["minecraft:chest_6"] = chestAt(23, 62, 1)   -- uretim cikis (crafter'in ustu)
WIRED["minecraft:chest_7"] = chestAt(32, 50, -8)  -- atolye
WIRED["minecraft:furnace_0"] = chestAt(33, 50, -8); World.invSize[WIRED["minecraft:furnace_0"]] = 3
WIRED["minecraft:furnace_1"] = chestAt(34, 50, -8); World.invSize[WIRED["minecraft:furnace_1"]] = 3
World.furnaces = { WIRED["minecraft:furnace_0"], WIRED["minecraft:furnace_1"] }
-- disket surucusu: dogum hucresinin (23,60,1) kuzeyinde
World.drives = {}
World.set(23, 60, 0, "computercraft:disk_drive")
World.drives[K(23, 60, 0)] = { dir = SIMDIR .. "/disk0" }
os.execute("mkdir -p " .. SIMDIR .. "/disk0")
-- genel depoda dis dunyadan gelen ve onceden toplanmis malzemeler
do
  local st = World.inv[WIRED["minecraft:chest_3"]]
  local seed = { { "minecraft:ender_eye", 3 }, { "minecraft:oak_log", 9 }, { "minecraft:sand", 12 }, { "minecraft:raw_iron", 21 },
    { "minecraft:raw_gold", 24 }, { "minecraft:diamond", 9 }, { "minecraft:redstone", 3 }, { "minecraft:cobblestone", 64 } }
  for _, it in ipairs(seed) do invInsert(st, it[1], it[2]) end
end
-- Chunk yukleme: sabit yuklu bolge (us, karakol, solo sahasi) + her loader turtle'in cevresi (yaricap 1)
function CHUNK_LOADED(x, z)
  local cx, cz = math.floor(x / 16), math.floor(z / 16)
  if cx >= -1 and cx <= 3 and cz >= -3 and cz <= 1 then return true end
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
  cos.time = function() return 0 end
  cos.date = function() return string.format("%07.2f", NOW) end
  cos.getComputerID = function() return c.id end
  cos.getComputerLabel = function() return c.label end
  cos.setComputerLabel = function(l) c.label = l end
  cos.reboot = function() error("reboot", 0) end
  env.os = cos
  env.sleep = cos.sleep

  -- fs (real dir)
  c.mounts = opts.mounts or {}
  local function rp(p)
    p = p:gsub("^/", "")
    local top, rest = p:match("^([^/]+)/?(.*)$")
    if top and c.mounts[top] then return c.mounts[top] .. "/" .. rest end
    return c.files .. "/" .. p
  end
  c.rp = rp
  local fsapi = {}
  fsapi.exists = function(p) local f = io.open(rp(p), "r"); if f then f:close(); return true end; return os.execute("test -e '" .. rp(p) .. "'") == true end
  fsapi.makeDir = function(p) os.execute("mkdir -p '" .. rp(p) .. "'") end
  fsapi.delete = function(p) os.execute("rm -rf '" .. rp(p) .. "'") end
  fsapi.combine = function(a, b) local r = (a .. "/" .. b):gsub("//", "/"):gsub("^/", ""); return r end
  fsapi.isDir = function(p) return os.execute("test -d '" .. rp(p) .. "'") == true end
  fsapi.list = function(p)
    local h = io.popen("ls -A '" .. rp(p) .. "' 2>/dev/null")
    local r = {}
    for l in h:lines() do r[#r + 1] = l end
    h:close()
    return r
  end
  fsapi.copy = function(a, b)
    os.execute("mkdir -p \"$(dirname '" .. rp(b) .. "')\" && cp -r '" .. rp(a) .. "' '" .. rp(b) .. "'")
  end
  fsapi.getDir = function(p) return p:match("^(.*)/[^/]*$") or "" end
  fsapi.open = function(p, mode)
    if mode == "w" or mode == "a" then os.execute("mkdir -p '" .. rp(fsapi.getDir(p)) .. "'") end
    local f = io.open(rp(p), mode)
    if not f then return nil end
    return {
      write = function(s) f:write(s) end,
      writeLine = function(s) f:write(s, "\n") end,
      readAll = function() return f:read("a") end,
      readLine = function() return f:read("l") end,
      close = function() f:close() end,
    }
  end
  env.fs = fsapi

  env.textutils = { serialize = serialize, unserialize = unserialize, formatTime = function() return "" end }

  -- peripherals
  local monitor = {
    getSize = function() return 100, 50 end,
    setTextScale = function() end, clear = function() end, clearLine = function() end,
    setCursorPos = function() end, setBackgroundColor = function(col) assert(type(col) == "number") end,
    setTextColor = function(col) assert(type(col) == "number", "bad color") end, write = function(s) assert(type(s) == "string") end,
    blit = function(a, b, cc) assert(#a == #b and #b == #cc, "blit len mismatch " .. #a .. " " .. #b .. " " .. #cc) assert(not b:find("[^0-9a-f]") and not cc:find("[^0-9a-f]"), "bad blit chars") end,
  }
  local periph = {}
  local sides = {}
  if c.turtle then
    sides.right = "modem"
    if c.kind == "loader" then sides.left = "chunky" end
  else
    sides.top = "modem"
    if opts.monitor then sides.left = "monitor" end
  end
  local wired = opts.wired or {}
  local drives = opts.drives or {}
  local function invObj(key)
    local chest = World.inv[key]
    local size = World.invSize[key] or 27
    return {
      size = function() return size end,
      list = function() local r = {} for i = 1, size do if chest[i] then r[i] = { name = chest[i].name, count = chest[i].count, nbt = chest[i].nbt } end end return r end,
      getItemDetail = function(i) local st = chest[i]; return st and { name = st.name, count = st.count } end,
      pushItems = function(to, slot, limit, toSlot)
        local st = chest[slot]
        if not st or not wired[to] then return 0 end
        local tk = wired[to]
        local n = invInsert(World.inv[tk], st.name, math.min(limit or st.count, st.count), toSlot, st.nbt, World.invSize[tk])
        st.count = st.count - n
        if st.count == 0 then chest[slot] = nil end
        return n
      end,
    }
  end
  periph.getNames = function() local r = {} for s in pairs(sides) do r[#r + 1] = s end for n in pairs(wired) do r[#r + 1] = n end for n in pairs(drives) do r[#r + 1] = n end return r end
  periph.getType = function(s)
    if c.turtle and (s == "top" or s == "bottom" or s == "front") then
      local x, y, z = c.pos.x, c.pos.y, c.pos.z
      if s == "top" then y = y + 1 elseif s == "bottom" then y = y - 1
      else local v = ({ [0] = { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 } })[c.dir]; x, z = x + v[1], z + v[2] end
      if World.inv[K(x, y, z)] then return "minecraft:chest", "inventory" end
    end
    if wired[s] then
      if World.invSize[wired[s]] == 3 then return "minecraft:furnace", "inventory" end
      return "minecraft:chest", "inventory"
    end
    if drives[s] then return "drive" end
    return sides[s]
  end
  periph.hasType = function(s, t) local a, b = periph.getType(s); return a == t or b == t end
  periph.wrap = function(s)
    if wired[s] then return invObj(wired[s]) end
    if drives[s] then return { getMountPath = function() return "disk" end, isDiskPresent = function() return true end } end
    if sides[s] == "modem" then return { isWireless = function() return true end } end
    if sides[s] == "monitor" then return monitor end
  end
  periph.getName = function(p) for s, t in pairs(sides) do if p == periph.wrap(s) or (t == "modem") then return s end end end
  periph.find = function(t, filt)
    for s, tt in pairs(sides) do if tt == t then local p = periph.wrap(s); if not filt or filt(s, p) then return p end end end
    return nil
  end
  periph.call = function(side, method, ...)
    if c.turtle and (side == "bottom" or side == "top" or side == "front") and method == "turnOn" then
      local x, y, z = c.pos.x, c.pos.y + (side == "top" and 1 or side == "bottom" and -1 or 0), c.pos.z
      local o = occupied(x, y, z)
      if not o then error("No peripheral attached", 0) end
      if o.off then BOOT(o) end
      return true
    end
    local p = periph.wrap(side)
    if not p or not p[method] then error("No such method " .. tostring(method), 0) end
    return p[method](...)
  end
  env.peripheral = periph

  -- rednet
  local rednet = {}
  rednet.open = function() c.modemOpen = true end
  rednet.send = function(id, msg, proto)
    local t = computers[id]
    if t and t.modemOpen then later(0.01, id, { "rednet_message", c.id, deepcopy(msg), proto, n = 4 }) end
    return true
  end
  rednet.broadcast = function(msg, proto)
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
  rednet.host = function(proto, name) c.host = { proto, name } end
  rednet.unhost = function() c.host = nil end
  rednet.lookup = function(proto, name)
    cos.sleep(0.1)
    for id, t in pairs(computers) do if t.host and t.host[1] == proto and t.host[2] == name then return id end end
  end
  env.rednet = rednet

  env.gps = { locate = function() cos.sleep(0.05); if c.turtle then return c.pos.x, c.pos.y, c.pos.z end return 0, 70, 0 end }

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
        if not c.warnedUnloaded then
          c.warnedUnloaded = true
          print(string.format("[%7.2f] #%d YUKLU OLMAYAN CHUNK'A GIREMEDI (%d,%d,%d)", NOW, c.id, x, y, z))
        end
        return false, "Cannot leave loaded world"
      end
      c.warnedUnloaded = nil
      c.pos = { x = x, y = y, z = z }
      c.fuel = c.fuel - 1
      return true
    end
    -- CC:Tweaked gibi: secili slottan baslayip sarmal sekilde yerlestir
    local function addItem(name, n, nbt)
      local ms = maxStack(name)
      for k = 0, 15 do
        local i = (c.sel - 1 + k) % 16 + 1
        local it = c.inv[i]
        if not it then c.inv[i] = { name = name, count = math.min(n, ms), nbt = nbt }; n = n - math.min(n, ms)
        elseif it.name == name and it.nbt == nbt and it.count < ms then local add = math.min(n, ms - it.count); it.count = it.count + add; n = n - add end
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
      if o then o.addItem(it.name, n, it.nbt)
      elseif chest then
        n = invInsert(chest, it.name, n, nil, it.nbt, World.invSize[K(x, y, z)])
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
          if not addItem(st.name, take, st.nbt) then return false end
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
    T.place = function() return false end
    T.placeDown = function()
      wait()
      local it = c.inv[c.sel]
      if not it or it.name ~= "computercraft:turtle_normal" then return false, "Cannot place" end
      local x, y, z = c.pos.x, c.pos.y - 1, c.pos.z
      if not PASS[World.get(x, y, z)] or occupied(x, y, z) then return false, "Cannot place" end
      it.count = it.count - 1
      if it.count == 0 then c.inv[c.sel] = nil end
      local nb = makeComputer({ turtle = true, kind = "miner", pos = { x = x, y = y, z = z }, dir = c.dir, fuel = 0, off = true, verbose = true })
      World.born = (World.born or 0) + 1
      print(string.format("[%7.2f] DOGUM: yeni turtle #%d (%d,%d,%d), upgrade=%s", NOW, nb.id, x, y, z, tostring(it.nbt)))
      table.insert(tlist, nb)
      return true
    end
    T.craft = function(limit)
      wait()
      if c.kind ~= "crafter" then return false, "No crafting table" end
      for _, i in ipairs({ 4, 8, 12, 13, 14, 15, 16 }) do if c.inv[i] then return false, "Non-grid item" end end
      local cells = {}
      for k = 1, 9 do cells[k] = c.inv[Recipes.GRID_SLOT[k]] end
      local cands = {}
      for name, r in pairs(Recipes.RECIPES) do cands[#cands + 1] = { out = name, r = r } end
      cands[#cands + 1] = { out = "computercraft:turtle_normal", r = Recipes.finalRecipe("ender"), nbt = "pickaxe+ender" }
      cands[#cands + 1] = { out = "computercraft:turtle_normal", r = Recipes.finalRecipe("wireless"), nbt = "pickaxe+wireless" }
      for _, cd in ipairs(cands) do
        local ok = true
        for k = 1, 9 do
          local g, it = cd.r.grid[k], cells[k]
          if (g == nil) ~= (it == nil) or (g and not Recipes.matches(g, it.name)) then ok = false; break end
          if g and maxStack(it.name) == 1 and it.nbt then ok = false; break end
        end
        if ok then
          local times = limit or 64
          for k = 1, 9 do if cells[k] then times = math.min(times, cells[k].count) end end
          local out = cd.out
          if out == "#planks" then out = cells[1].name:gsub("_log$", "_planks") end
          for k = 1, 9 do
            local it = cells[k]
            if it then it.count = it.count - times; if it.count == 0 then c.inv[Recipes.GRID_SLOT[k]] = nil end end
          end
          addItem(out, cd.r.n * times, cd.nbt)
          World.crafted = World.crafted or {}
          World.crafted[out] = (World.crafted[out] or 0) + cd.r.n * times
          return true
        end
      end
      return false, "No matching recipes"
    end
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

  local running = {}
  env.shell = {
    run = function(path, ...)
      local f = assert(loadfile(rp(path), "t", env))
      running[#running + 1] = path:gsub("^/", "")
      local r = table.pack(pcall(f, ...))
      running[#running] = nil
      if not r[1] then error(r[2], 0) end
      return true
    end,
    getRunningProgram = function() return running[#running] or "" end,
  }
  c.env = env
  c.boot = function(realPath, args, relName)
    local mainF = assert(loadfile(realPath, "t", env))
    running[1] = relName or "startup.lua"
    c.co = coroutine.create(function() return mainF(table.unpack(args or {})) end)
    c.filter = nil
    c.off = false
    table.insert(c.events, { n = 0 })
  end
  if opts.off then
    c.off = true
  else
    c.boot(SRC .. "/" .. opts.program, opts.args, opts.program)
  end
  return c
end

-- kapali bir turtle'i ac: bitisik disket surucusunde startup.lua varsa onu, yoksa kendi startup'ini calistir
function BOOT(c)
  local nb = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }
  for _, d in ipairs(nb) do
    local dr = World.drives[K(c.pos.x + d[1], c.pos.y + d[2], c.pos.z + d[3])]
    if dr then
      local f = io.open(dr.dir .. "/startup.lua", "r")
      if f then
        f:close()
        c.mounts.disk = dr.dir
        print(string.format("[%7.2f] #%d diskten aciliyor", NOW, c.id))
        return c.boot(dr.dir .. "/startup.lua", {}, "disk/startup.lua")
      end
    end
  end
  return c.boot(c.rp("startup.lua"), {}, "startup.lua")
end

------------------------------------------------------------ setup
local script = {
  { 1, "block add *granite good" },
  { 4, "outposts" },
  -- solo: tek miner kendi tunelini kazar
  { 5, "solo kazmaci 4" },
  { 5.5, "set kazmaci origin 14 43 -2" },
  { 6, "set kazmaci heading north" },
  { 6.5, "set kazmaci length 40" },
  { 6.7, "attach kazmaci base" },
  { 6.8, "set kazmaci fuelMargin 2900" },
  { 7, "start kazmaci" },
  -- suru: kalan turtle'lar 2 gruba bolunur, ust uste ilerler
  { 8, "autoswarm alpha 2" },
  { 8.5, "attach alpha base" },
  { 12, "grow base on" },
  { 9, "set alpha origin 6 39 -2" },
  { 9.5, "set alpha heading north" },
  { 10, "set alpha length 60" },
  { 11, "start alpha" },
  { 15, "units" },
  { 20, "blocks" },
  { 20.5, "info alpha" },
}
-- monitore dokunma senaryosu: {zaman, dugme etiketi} ("#n" = n. eslesme)
TOUCHES = {}
local function touchSeq(t0, labels) for i, l in ipairs(labels) do TOUCHES[#TOUCHES + 1] = { t0 + i * 0.3, l } end end
-- 1) panelden yeni focus blok: amethyst_block, simge $, renk purple
touchSeq(2, { "BLOK", "+ YENI BLOK", "(dokun ve yaz)", "a", "m", "e", "t", "h", "y", "s", "t", "_", "b", "l", "o", "c", "k", "TAMAM",
  "SEC#1", "$", "SEC#2", "purple", "EKLE", "GERI" })
-- 2) suru ayari panelden: rota uzunlugu 70
touchSeq(14, { "#alpha", "AYAR", "Rota uzunlugu", "TEMIZLE", "7", "0", "TAMAM", "Karakol:", "base", "GERI" })
-- 3) 3B goruntuleyici
touchSeq(150, { "3D", ">>", "UST", "YAKIN", "UZAK", ">", "^", "XRAY", "DETAY", "LIDER", "MERKEZ",
  "MOD:ORBIT", "ILERI", "BAK^", "MOD:YURU", "KAPAT" })
local ctl = makeComputer({ program = "controller.lua", label = "ctl", script = script, monitor = true, verbose = true })
local station = makeComputer({ program = "station.lua", label = "karakol", wired = WIRED, verbose = true,
  drives = { drive_0 = K(23, 60, 0) }, mounts = { disk = SIMDIR .. "/disk0" }, script = {
  { 0.5, "name base" }, { 0.7, "dock 20 60 2" }, { 0.9, "dir east" },
  { 1.1, "point add deposit 21 60 1 down minecraft:chest_1" },
  { 1.3, "point add fuel 22 60 1 up minecraft:chest_2" },
  { 1.5, "point add fuel 20 61 2 up minecraft:chest_3" },  -- dock bitisigi: reddedilmeli
  { 1.7, "role minecraft:chest_7 workshop" },
  { 1.8, "crafter in minecraft:chest_5" }, { 1.9, "crafter out minecraft:chest_6" },
  { 2.0, "drive drive_0" }, { 2.1, "birth 23 60 1" },
  { 2.2, "repl max 3" },
  { 2.4, "chests" },
  { 300, "repl status" },
  { 600, "status" },
} })
-- karakol bilgisayarina turtle dosyalari (install.lua station bunu yapar)
for _, f in ipairs({ "agent.lua", "lib/util.lua", "lib/config.lua", "lib/net.lua", "lib/blocks.lua", "lib/nav.lua" }) do
  os.execute("mkdir -p '" .. station.files .. "/hivemind/lib' && cp '" .. SRC .. "/" .. f .. "' '" .. station.files .. "/hivemind/" .. f .. "'")
end
tlist = {}
local crafterC = makeComputer({ program = "crafter.lua", args = { "base" }, turtle = true, kind = "crafter",
  pos = { x = 23, y = 61, z = 1 }, dir = 0, fuel = 100, label = "crafter", verbose = true })
for i = 0, 9 do
  tlist[#tlist + 1] = makeComputer({ program = "agent.lua", turtle = true, kind = "miner", pos = { x = i * 2 - 4, y = 60, z = 1 }, dir = 0, fuel = 3000,
    items = { [1] = { "minecraft:coal", 32 } } })
end
for i = 0, 3 do
  tlist[#tlist + 1] = makeComputer({ program = "agent.lua", turtle = true, kind = "loader", pos = { x = i * 2 + 1, y = 61, z = 3 }, dir = 2, fuel = 2000 })
end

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
  local found = 0
  for _, b in ipairs(P.buttons) do
    local l = (b.label or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if l == want or (#want > 2 and l:find(want, 1, true)) then
      found = found + 1
      if found == nth then
        table.insert(ctl.events, { "monitor_touch", "left", b.x1, b.y, n = 4 })
        print(string.format("[%7.2f] TOUCH '%s'", NOW, label))
        return
      end
    end
  end
  print(string.format("[%7.2f] TOUCH FAILED '%s' (ekranda yok)", NOW, label))
end
local lastReport = 0
while NOW < MAXTIME do
  local snap = {}
  for _, c in pairs(computers) do snap[#snap + 1] = c end
  for _, c in ipairs(snap) do if not c.off then runComputer(c) end end
  -- firinlar: 2 saniyede bir esya, 8 esyada bir komur
  if NOW - (World.lastFurnace or 0) >= 2 then
    World.lastFurnace = NOW
    for _, fk in ipairs(World.furnaces or {}) do
      local f = World.inv[fk]
      local inp, fuel = f[1], f[2]
      local out = inp and Recipes.SMELT_INPUT[inp.name]
      if out and (fuel and fuel.count > 0 or (World.burn or {})[fk]) and (not f[3] or (f[3].name == out and f[3].count < 64)) then
        World.burn = World.burn or {}
        if not World.burn[fk] or World.burn[fk] <= 0 then fuel.count = fuel.count - 1; if fuel.count == 0 then f[2] = nil end; World.burn[fk] = 8 end
        World.burn[fk] = World.burn[fk] - 1
        inp.count = inp.count - 1; if inp.count == 0 then f[1] = nil end
        if f[3] then f[3].count = f[3].count + 1 else f[3] = { name = out, count = 1 } end
        World.smelted = (World.smelted or 0) + 1
      end
    end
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
    if d.t <= NOW then local c = computers[d.cid]; if c and not c.dead then table.insert(c.events, d.ev) end
    else keep[#keep + 1] = d end
  end
  delayed = keep
  if NOW - lastReport >= 50 then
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
local cr = {}
for n, k in pairs(World.crafted or {}) do cr[#cr + 1] = n:gsub("minecraft:", ""):gsub("computercraft:", "cc:") .. "=" .. k end
print("yuklu olmayan chunk'a girme denemesi:", World.unloadedHits or 0)
print("uretilen:", table.concat(cr, " "), " eritilen:", World.smelted or 0, " dogan turtle:", World.born or 0)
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
for _, t in ipairs(tlist) do
  local inv = {}
  for i = 1, 16 do local it = t.inv[i]; if it then inv[#inv + 1] = it.name:gsub("minecraft:", "") .. "x" .. it.count end end
  print(string.format("#%d %s %s pos=%d,%d,%d fuel=%d dead=%s inv=%s", t.id, t.kind, t.label or "", t.pos.x, t.pos.y, t.pos.z, t.fuel, tostring(t.dead), table.concat(inv, ",")))
end
