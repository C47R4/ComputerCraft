-- Hivemind kontrolcu bilgisayari.
-- * Turtle'lari kaydeder, surulere atar, her surunun beynini calistirir
-- * Turtle'larin bildirdigi her blogu 3B haritaya yazar (/hivemap)
-- * Monitor varsa kontrol panelini, terminalde komut satirini calistirir
local U = require("lib.util")
local cfg = require("lib.config")
local net = require("lib.net")
local Map = require("lib.map")
local AStar = require("lib.astar")
local Sched = require("lib.sched")
local Swarm = require("lib.swarm")
local Panel = require("lib.panel")

local Ctl = { members = {}, swarms = {}, nextCmd = 0, logs = {}, dirty = false }

---------------------------------------------------------------- log
function Ctl.log(msg)
  local line = os.date("%H:%M:%S") .. " " .. msg
  Ctl.logs[#Ctl.logs + 1] = line
  if #Ctl.logs > 100 then table.remove(Ctl.logs, 1) end
  local f = fs.open("/hivemind/log.txt", "a")
  if f then f.writeLine(line); f.close() end
end

---------------------------------------------------------------- kalicilik
function Ctl.save()
  local data = { swarms = {}, members = {} }
  for name, sw in pairs(Ctl.swarms) do data.swarms[name] = sw:serialize() end
  for id, m in pairs(Ctl.members) do
    data.members[id] = { id = id, label = m.label, kind = m.kind, pos = m.pos, dir = m.dir }
  end
  local f = fs.open(cfg.stateFile, "w")
  f.write(textutils.serialize(data))
  f.close()
  Map.save()
  Ctl.dirty = false
end

function Ctl.load()
  if not fs.exists(cfg.stateFile) then return end
  local f = fs.open(cfg.stateFile, "r")
  local data = textutils.unserialize(f.readAll())
  f.close()
  if type(data) ~= "table" then return end
  for id, m in pairs(data.members or {}) do
    Ctl.members[id] = { id = id, label = m.label, kind = m.kind, pos = m.pos, dir = m.dir, lastDone = 0 }
  end
  for name, sd in pairs(data.swarms or {}) do
    local sw = Swarm.new(Ctl, name, sd)
    Ctl.swarms[name] = sw
    for slot, id in pairs(sw.slots) do
      local m = Ctl.members[id]
      if m then m.swarm, m.slot = name, slot else sw.slots[slot] = nil end
    end
  end
end

---------------------------------------------------------------- komut / yol
function Ctl.command(m, op, params)
  local id = math.max(Ctl.nextCmd + 1, os.epoch("utc"))
  Ctl.nextCmd = id
  local msg = params or {}
  msg.t, msg.id, msg.op = "cmd", id, op
  m.lastCmd = msg
  m.pending = id
  net.send(m.id, msg)
  return id
end

function Ctl.path(from, to, max)
  if not from or not to then return {}, false end
  return AStar.find(from, to, Map.passable, max or cfg.astarMax)
end

---------------------------------------------------------------- mesajlar
function Ctl.handle(id, msg)
  if type(msg) ~= "table" then return end
  local m = Ctl.members[id]
  if msg.t == "hello" or msg.t == "hb" then
    if not m then
      m = { id = id, lastDone = 0 }
      Ctl.members[id] = m
      Ctl.log("Yeni turtle #" .. id .. " (" .. tostring(msg.kind) .. ")")
      Ctl.dirty = true
    end
    m.kind, m.label, m.pos, m.dir = msg.kind, msg.label, msg.pos, msg.dir
    m.fuel, m.fuelItems, m.free, m.full = msg.fuel, msg.fuelItems, msg.free, msg.full
    m.state, m.ores, m.mined = msg.state, msg.ores, msg.mined
    m.lastSeen = U.now()
    if msg.t == "hello" then
      net.send(id, { t = "role", swarm = m.swarm, slot = m.slot })
      if m.pending and m.lastCmd then net.send(id, m.lastCmd) end
    end
  elseif not m then
    net.send(id, { t = "hello_req" })
  elseif msg.t == "ack" then
    m.lastSeen = U.now()
    if msg.pos then m.pos = msg.pos end
    if msg.dir then m.dir = msg.dir end
    if msg.id >= (m.lastDone or 0) then
      m.lastDone, m.lastOk, m.lastWhy = msg.id, msg.ok, msg.why
    end
    if m.pending == msg.id then m.pending = nil end
  elseif msg.t == "scan" and type(msg.b) == "table" then
    m.lastSeen = U.now()
    local sw = m.swarm and Ctl.swarms[m.swarm]
    for _, b in ipairs(msg.b) do
      Map.set(b[1], b[2], b[3], b[4])
      if sw and U.isOre(b[4], cfg) then sw:onOre({ x = b[1], y = b[2], z = b[3] }, b[4]) end
    end
  end
end

---------------------------------------------------------------- suru yonetimi
function Ctl.newSwarm(name)
  if not name then
    local i = 1
    while Ctl.swarms["suru" .. i] do i = i + 1 end
    name = "suru" .. i
  end
  if Ctl.swarms[name] then return nil, "bu isimde suru var" end
  local sw = Swarm.new(Ctl, name)
  Ctl.swarms[name] = sw
  Sched.spawn(function() sw:run() end, "swarm:" .. name)
  Ctl.log("Suru olusturuldu: " .. name)
  Ctl.dirty = true
  return sw
end

function Ctl.deleteSwarm(sw)
  for slot, id in pairs(sw.slots) do
    local m = Ctl.members[id]
    if m then m.swarm, m.slot = nil, nil end
  end
  sw.deleted = true
  sw.state = "deleted"
  Ctl.swarms[sw.name] = nil
  Ctl.dirty = true
end

function Ctl.unassign(m)
  if m.swarm and Ctl.swarms[m.swarm] then
    local sw = Ctl.swarms[m.swarm]
    if sw.slots[m.slot] == m.id then sw.slots[m.slot] = nil end
  end
  m.swarm, m.slot = nil, nil
  net.send(m.id, { t = "role" })
  Ctl.dirty = true
end

function Ctl.assign(sw, slot, m)
  local valid = false
  for _, s in ipairs(Swarm.SLOTS) do if s == slot then valid = true end end
  if not valid then return false, "gecersiz slot: " .. tostring(slot) end
  local old = sw.slots[slot] and Ctl.members[sw.slots[slot]]
  if old then Ctl.unassign(old) end
  Ctl.unassign(m)
  sw.slots[slot] = m.id
  m.swarm, m.slot = sw.name, slot
  net.send(m.id, { t = "role", swarm = sw.name, slot = slot })
  Ctl.dirty = true
  return true
end

-- Bos slotlari bosta olan cevrimici turtle'larla doldur
function Ctl.fill(sw)
  local free = { miner = {}, loader = {} }
  for _, m in pairs(Ctl.members) do
    if not m.swarm and U.online(m) then
      local k = (m.kind == "loader") and "loader" or "miner"
      free[k][#free[k] + 1] = m
    end
  end
  local ref = sw.origin or (sw:member("leader") and sw:member("leader").pos)
  local function byDist(a, b)
    if ref and a.pos and b.pos then return U.manhattan(a.pos, ref) < U.manhattan(b.pos, ref) end
    return a.id < b.id
  end
  table.sort(free.miner, byDist)
  table.sort(free.loader, byDist)
  local n = 0
  for _, slot in ipairs(Swarm.MINERS) do
    if not sw.slots[slot] and #free.miner > 0 then Ctl.assign(sw, slot, table.remove(free.miner, 1)); n = n + 1 end
  end
  for _, slot in ipairs(Swarm.LOADERS) do
    if not sw.slots[slot] and #free.loader > 0 then Ctl.assign(sw, slot, table.remove(free.loader, 1)); n = n + 1 end
  end
  Ctl.log("[" .. sw.name .. "] " .. n .. " turtle atandi")
  return n
end

function Ctl.action(sw, act)
  local st = sw.state
  if act == "deploy" then
    if st == "mining" or st == "recalling" then return false, "once durdurun" end
    sw:setState("deploying", "Deploy basliyor")
  elseif act == "start" then
    if st == "idle" then
      sw.autoStart = true
      sw:setState("deploying", "Deploy + kazi basliyor")
    elseif st == "ready" or st == "paused" or st == "parked" or st == "error" then
      if not sw.origin then return false, "once deploy edin" end
      sw:setState("mining", "Kazi basladi")
    end
  elseif act == "pause" then
    sw:setState("paused", "Duraklatildi")
  elseif act == "recall" then
    if not sw.origin then return false, "suru hic yerlesmedi" end
    sw:setState("recalling", "Geri cagriliyor")
  elseif act == "stop" then
    for _, id in pairs(sw.slots) do
      local m = Ctl.members[id]
      if m then Ctl.command(m, "stop") end
    end
    sw.ops, sw.busy = {}, {}
    sw:setState("paused", "Acil durdurma")
  else
    return false, "bilinmeyen eylem"
  end
  return true
end

---------------------------------------------------------------- komut satiri
local HELP = [[
list                     turtle listesi
swarms                   suru listesi
new <ad>                 yeni suru
del <ad>                 suruyu sil
fill <ad>                bos turtle'lari ata
assign <ad> <slot> <id>  slot: leader L1-3 R1-3 M S1 S2
unassign <id>
set <ad> <anahtar> <deger>
   origin <x> <y> <z> | origin clear
   heading north|east|south|west
   length spread detourMax loaderRadius veinMax
   veinRadius veinReach stepTimeout fuelMargin ...
info <ad>
deploy|start|pause|recall|stop <ad>
log [n]    save    ores    exit]]

local function getSwarm(name)
  local sw = Ctl.swarms[name or ""]
  if not sw then error("suru bulunamadi: " .. tostring(name), 0) end
  return sw
end

local CMDS = {}

CMDS.help = function() print(HELP) end

CMDS.list = function()
  local ids = {}
  for id in pairs(Ctl.members) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local m = Ctl.members[id]
    local on = U.online(m)
    term.setTextColor(on and colors.lime or colors.red)
    print(("#%-4d %-6s %-10s F:%-6s %s %s"):format(id, tostring(m.kind), (m.swarm or "-") .. "/" .. (m.slot or "-"),
      tostring(m.fuel), m.pos and U.key(m.pos) or "?", tostring(m.state)))
  end
  term.setTextColor(colors.white)
end

CMDS.swarms = function()
  for name, sw in pairs(Ctl.swarms) do
    local on, tot = sw:onlineCount()
    print(("%-10s %-10s uye %d/%d s=%d d=%d"):format(name, sw.state, on, tot, sw.s, sw.d))
  end
end

CMDS.new = function(a)
  local sw, err = Ctl.newSwarm(a[1])
  if not sw then error(err, 0) end
  print("Olusturuldu: " .. sw.name)
end

CMDS.del = function(a) Ctl.deleteSwarm(getSwarm(a[1])); print("Silindi") end

CMDS.fill = function(a) print(Ctl.fill(getSwarm(a[1])) .. " turtle atandi") end

CMDS.assign = function(a)
  local sw = getSwarm(a[1])
  local m = Ctl.members[tonumber(a[3] or "")]
  if not m then error("turtle bulunamadi", 0) end
  local ok, err = Ctl.assign(sw, a[2], m)
  if not ok then error(err, 0) end
  print("Atandi")
end

CMDS.unassign = function(a)
  local m = Ctl.members[tonumber(a[1] or "")]
  if not m then error("turtle bulunamadi", 0) end
  Ctl.unassign(m)
  print("Cikarildi")
end

CMDS.set = function(a)
  local sw = getSwarm(a[1])
  local key = a[2]
  if key == "origin" then
    if a[3] == "clear" then sw.origin = nil
    else
      local x, y, z = tonumber(a[3]), tonumber(a[4]), tonumber(a[5])
      if not (x and y and z) then error("origin <x> <y> <z>", 0) end
      sw.origin = { x = x, y = y, z = z }
    end
  elseif key == "heading" then
    local d = U.parseDir(a[3])
    if not d then error("yon: north/east/south/west", 0) end
    sw.heading = d
  elseif key and sw.cfg[key] ~= nil then
    local v = tonumber(a[3])
    if not v then error("sayi bekleniyor", 0) end
    sw.cfg[key] = v
  else
    error("bilinmeyen anahtar: " .. tostring(key), 0)
  end
  Ctl.dirty = true
  print("Tamam")
end

CMDS.info = function(a)
  local sw = getSwarm(a[1])
  print("Durum: " .. sw.state .. " - " .. sw.msg)
  print("Baslangic: " .. (sw.origin and U.key(sw.origin) or "-") .. " yon " .. U.dirName(sw.heading))
  print(("s=%d d=%d damar=%d atlanan=%d adim=%d"):format(sw.s, sw.d, sw.stats.veins, sw.stats.skipped, sw.stats.steps))
  local keys = {}
  for k in pairs(sw.cfg) do keys[#keys + 1] = k end
  table.sort(keys)
  local line = ""
  for _, k in ipairs(keys) do line = line .. k .. "=" .. tostring(sw.cfg[k]) .. " " end
  print(line)
  for _, slot in ipairs(Swarm.SLOTS) do
    local m = sw:member(slot)
    if m then print(("  %-6s #%d %s"):format(slot, m.id, U.online(m) and "online" or "OFFLINE")) end
  end
end

for _, act in ipairs({ "deploy", "start", "pause", "recall", "stop" }) do
  CMDS[act] = function(a)
    local ok, err = Ctl.action(getSwarm(a[1]), act)
    print(ok and "Tamam" or ("Hata: " .. tostring(err)))
  end
end

CMDS.log = function(a)
  local n = tonumber(a[1] or "") or 15
  for i = math.max(1, #Ctl.logs - n + 1), #Ctl.logs do print(Ctl.logs[i]) end
end

CMDS.save = function() Ctl.save(); print("Kaydedildi") end

CMDS.ores = function()
  local st = Map.oreStats(function(n) return U.isOre(n, cfg) end)
  print("Haritadaki (kazilmamis) cevherler:")
  for n, c in pairs(st) do print(("  %-28s %d"):format(n, c)) end
  print("Bilinen hucre: " .. Map.known)
end

CMDS.exit = function() Sched.stop() end

local function shellTask()
  print("Hivemind kontrolcu hazir. 'help' yazin.")
  local history = {}
  while true do
    term.setTextColor(colors.yellow)
    write("hive> ")
    term.setTextColor(colors.white)
    local line = read(nil, history)
    if line and line ~= "" then
      history[#history + 1] = line
      local args = U.split(line)
      local c = table.remove(args, 1)
      local f = CMDS[c]
      if not f then
        printError("Bilinmeyen komut. 'help' yazin.")
      else
        local ok, err = pcall(f, args)
        if not ok then printError(tostring(err)) end
      end
    end
  end
end

---------------------------------------------------------------- gorevler
local function receiverTask()
  while true do
    local id, msg = net.receive()
    local ok, err = pcall(Ctl.handle, id, msg)
    if not ok then Ctl.log("Mesaj hatasi: " .. tostring(err)) end
  end
end

local function saverTask()
  while true do
    os.sleep(cfg.saveInterval)
    local ok, err = pcall(Ctl.save)
    if not ok then Ctl.log("Kayit hatasi: " .. tostring(err)) end
  end
end

---------------------------------------------------------------- baslangic
term.clear()
term.setCursorPos(1, 1)
print("== HIVEMIND KONTROLCU #" .. os.getComputerID() .. " ==")
Map.init(cfg.mapDir)
Ctl.load()
net.open()
rednet.host(cfg.protocol, cfg.controllerHost)
net.broadcast({ t = "hello_req" })

Sched.spawn(receiverTask, "net")
Sched.spawn(saverTask, "save")
Sched.spawn(function() Panel.run(Ctl) end, "panel")
Sched.spawn(shellTask, "shell")
for name, sw in pairs(Ctl.swarms) do
  Sched.spawn(function() sw:run() end, "swarm:" .. name)
end

Sched.run()
print("Kaydediliyor...")
Ctl.save()
rednet.unhost(cfg.protocol)
print("Kontrolcu kapandi.")
