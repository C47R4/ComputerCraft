-- Hivemind karakol sunucusu.
--
-- Karakoldaki bilgisayarda calisir. Kurulum:
--   * Ender modem (kontrolcuyle konusmak icin)
--   * Kablolu modem agi: tum sandiklar (nokta sandiklari + genel depo) bu aga bagli
--
-- Temel gorev:
--   * Noktalarini (yakit / bosaltma) kontrolcuye bildirmek
--   * Bosaltma sandiklarindaki her esyaya bakmak: yakitsa yakit noktalarinin sandigina,
--     degilse genel depoya tasimak. (temizlik/ayiklama yapmaz)
--   Bir role atanmamis her sandik genel depodur.
--
-- Cogalma (istege bagli, "repl on"):
--   * Atolye sandiklari: cogalma malzemesi burada ayrilir (genel depoya/trene gitmez)
--   * Firinlar (kablolu agda): ham demir/altin, kirik tas, kum eritilir
--   * Crafter turtle (crafter.lua): onunde uretim giris sandigi, ustunde cikis sandigi,
--     altinda dogum hucresi; dogum hucresine bitisik disket surucusu
--   * Malzeme yetince kazici turtle uretilir, dogum hucresine konur, diskten program yukleyip
--     kontrolcuye katilir. Kontrolcu onu karakolun birimlerine dagitir.
local U = require("lib.util")
local cfg = require("lib.config")
local net = require("lib.net")
local Outpost = require("lib.outpost")
local Recipes = require("lib.recipes")

local CFG_FILE = "/hivemind/station.cfg"
local S = {
  name = nil, dock = nil, dir = 0, points = {}, nextId = 1,
  workshop = {}, craftIn = nil, craftOut = nil, drive = nil, birth = nil,
  repl = { on = false, modem = "ender", max = 4, built = 0 },
}
local status = { fuel = 0, storageFree = 0, storageSlots = 0, pending = 0, moved = 0, warn = nil }
local repl = { state = "kapali", missing = {}, smelt = {}, err = nil, step = nil }
local controller = nil
local crafter = nil
local acks, cftId = {}, 0

---------------------------------------------------------------- kayit
local SAVE_KEYS = { "name", "dock", "dir", "points", "nextId", "workshop", "craftIn", "craftOut", "drive", "birth", "repl" }

local function save()
  local d = {}
  for _, k in ipairs(SAVE_KEYS) do d[k] = S[k] end
  local f = fs.open(CFG_FILE, "w")
  f.write(textutils.serialize(d))
  f.close()
end

local function load()
  if not fs.exists(CFG_FILE) then return end
  local f = fs.open(CFG_FILE, "r")
  local d = textutils.unserialize(f.readAll())
  f.close()
  if type(d) == "table" then
    for _, k in ipairs(SAVE_KEYS) do if d[k] ~= nil then S[k] = d[k] end end
  end
end

---------------------------------------------------------------- sandiklar
local function hasType(n, want)
  local types = { peripheral.getType(n) }
  for _, t in ipairs(types) do if t == want or tostring(t):find(want, 1, true) then return true end end
  return false
end

local function isInventory(n)
  if hasType(n, "inventory") then return true end
  local p = peripheral.wrap(n)
  return p ~= nil and type(p.list) == "function" and type(p.pushItems) == "function"
end

local function isFurnace(n) return hasType(n, "furnace") end

local function inventories()
  local r = {}
  for _, n in ipairs(peripheral.getNames()) do
    if isInventory(n) then r[#r + 1] = n end
  end
  table.sort(r)
  return r
end

local function pointOfChest(n)
  for _, p in ipairs(S.points) do if p.chest == n then return p end end
  return nil
end

local function isWorkshop(n)
  for _, w in ipairs(S.workshop) do if w == n then return true end end
  return false
end

local function roleOf(n)
  local p = pointOfChest(n)
  if p then return p.type .. " #" .. p.id end
  if isWorkshop(n) then return "atolye" end
  if n == S.craftIn then return "uretim giris" end
  if n == S.craftOut then return "uretim cikis" end
  if isFurnace(n) then return "firin" end
  return nil
end

local function storageChests()
  local r = {}
  for _, n in ipairs(inventories()) do
    if not roleOf(n) then r[#r + 1] = n end
  end
  return r
end

local function furnaces()
  local r = {}
  for _, n in ipairs(inventories()) do if isFurnace(n) then r[#r + 1] = n end end
  return r
end

local function fuelChests()
  local r = {}
  for _, p in ipairs(S.points) do if p.type == "fuel" then r[#r + 1] = p.chest end end
  return r
end

local function fuelCount(chest)
  local inv = peripheral.wrap(chest)
  if not inv then return 0 end
  local n = 0
  for _, it in pairs(inv.list()) do
    if cfg.fuelItems[it.name] then n = n + it.count end
  end
  return n
end

-- bir slottaki esyayi hedef listesine sirayla dagit; tasinan miktari dondur
local function pushTo(inv, slot, count, targets)
  local moved = 0
  for _, t in ipairs(targets) do
    if moved >= count then break end
    local ok, n = pcall(inv.pushItems, t, slot, count - moved)
    if ok and n then moved = moved + n end
  end
  return moved
end

local function moveAll(from, targets)
  local inv = from and peripheral.wrap(from)
  if not inv then return end
  for slot, it in pairs(inv.list()) do pushTo(inv, slot, it.count, targets) end
end

-- atolyedeki malzemeler: { [esya] = adet }
local function workshopStock()
  local s = {}
  for _, w in ipairs(S.workshop) do
    local inv = peripheral.wrap(w)
    if inv then
      for _, it in pairs(inv.list()) do s[it.name] = (s[it.name] or 0) + it.count end
    end
  end
  return s
end

local function countMatching(stock, want)
  local n = 0
  for name, c in pairs(stock) do if Recipes.matches(want, name) then n = n + c end end
  return n
end

---------------------------------------------------------------- tasima
local function sortTick()
  local fuelTargets, depositChests = fuelChests(), {}
  for _, p in ipairs(S.points) do
    if p.type == "deposit" then depositChests[#depositChests + 1] = p.chest end
  end
  local storage = storageChests()
  local wstock = (S.repl.on and #S.workshop > 0) and workshopStock() or nil
  local pending = 0
  status.warn = nil
  for _, dc in ipairs(depositChests) do
    local inv = peripheral.wrap(dc)
    if inv then
      for slot, it in pairs(inv.list()) do
        local moved = 0
        if cfg.fuelItems[it.name] then
          moved = pushTo(inv, slot, it.count, fuelTargets)        -- yakit -> yakit sandiklari
        elseif wstock then
          -- cogalma acikken eksik malzeme once atolyeye
          local target, want = Recipes.stockTarget(it.name)
          if target then
            local short = target - countMatching(wstock, want)
            if short > 0 then
              local m = pushTo(inv, slot, math.min(short, it.count), S.workshop)
              moved = moved + m
              wstock[it.name] = (wstock[it.name] or 0) + m
            end
          end
        end
        if moved < it.count then
          moved = moved + pushTo(inv, slot, it.count - moved, storage)   -- geri kalan -> genel depo
        end
        status.moved = status.moved + moved
        if moved < it.count then
          pending = pending + (it.count - moved)
          status.warn = "genel depo dolu"
        end
      end
    end
  end
  status.pending = pending
  local free, slots = 0, 0
  for _, n in ipairs(storage) do
    local inv = peripheral.wrap(n)
    local size = inv.size()
    local used = 0
    for _ in pairs(inv.list()) do used = used + 1 end
    slots = slots + size
    free = free + (size - used)
  end
  status.storageFree, status.storageSlots = free, slots
  local fuel = 0
  for _, p in ipairs(S.points) do
    if p.type == "fuel" then p.stock = fuelCount(p.chest); fuel = fuel + p.stock end
  end
  status.fuel = fuel
end

-- Cogalma acikken: atolyede eksik olan malzemeyi genel depodan cek
local function stockWorkshop()
  if not (S.repl.on and #S.workshop > 0) then return end
  local wstock = workshopStock()
  local short = {}
  for _, s in ipairs(Recipes.STOCK) do
    local need = s.n - countMatching(wstock, s.want)
    if need > 0 then short[#short + 1] = { want = s.want, n = need } end
  end
  if #short == 0 then return end
  for _, st in ipairs(storageChests()) do
    local inv = peripheral.wrap(st)
    for slot, it in pairs(inv.list()) do
      for _, sh in ipairs(short) do
        if sh.n > 0 and Recipes.matches(sh.want, it.name) then
          sh.n = sh.n - pushTo(inv, slot, math.min(sh.n, it.count), S.workshop)
        end
      end
    end
  end
end

-- Firinlar: ciktiyi atolyeye al, yakit ekle, eritilecek ham maddeyi koy
local function furnaceTick()
  if not (S.repl.on and #S.workshop > 0) then return end
  local demand = {}
  for out, n in pairs(repl.smelt) do
    local raw = Recipes.SMELT[out]
    if raw then demand[raw] = (demand[raw] or 0) + n end
  end
  local wstock = workshopStock()
  for _, f in ipairs(furnaces()) do
    local inv = peripheral.wrap(f)
    local l = inv.list()
    if l[3] then pushTo(inv, 3, l[3].count, S.workshop) end
    -- yakit
    if not l[2] or l[2].count < 8 then
      local want = 16 - (l[2] and l[2].count or 0)
      for _, fc in ipairs(fuelChests()) do
        local src = peripheral.wrap(fc)
        for slot, it in pairs(src.list()) do
          if want > 0 and cfg.fuelItems[it.name] and (not l[2] or l[2].name == it.name) then
            local ok, m = pcall(src.pushItems, f, slot, want, 2)
            if ok and m then want = want - m end
          end
        end
      end
    end
    -- girdi
    if not l[1] then
      for raw, n in pairs(demand) do
        if n > 0 and (wstock[raw] or 0) > 0 then
          for _, w in ipairs(S.workshop) do
            local src = peripheral.wrap(w)
            for slot, it in pairs(src.list()) do
              if n > 0 and it.name == raw then
                local ok, m = pcall(src.pushItems, f, slot, math.min(16, n), 1)
                if ok and m and m > 0 then n = n - m; wstock[raw] = wstock[raw] - m; demand[raw] = n end
              end
            end
          end
          break
        end
      end
    end
  end
end

---------------------------------------------------------------- crafter
local function crafterCall(msg, timeout)
  if not crafter then return false, "crafter bagli degil" end
  cftId = cftId + 1
  local id = cftId
  msg.t, msg.id = "cft", id
  net.send(crafter, msg)
  local deadline = os.clock() + (timeout or 30)
  while os.clock() < deadline do
    if acks[id] then
      local a = acks[id]
      acks[id] = nil
      return a.ok, a.why
    end
    os.sleep(0.2)
  end
  return false, "crafter yanit vermedi"
end

-- want (isim/etiket) esyasindan n tanesini uretim giris sandiginin `cell` slotuna koy
local function pullInto(cell, want, n)
  local moved, chosen = 0, nil
  for _, w in ipairs(S.workshop) do
    local inv = peripheral.wrap(w)
    for slot, it in pairs(inv.list()) do
      if moved < n and Recipes.matches(want, it.name) and (not chosen or chosen == it.name) then
        local ok, m = pcall(inv.pushItems, S.craftIn, slot, n - moved, cell)
        if ok and m and m > 0 then moved = moved + m; chosen = it.name end
      end
    end
  end
  return moved
end

local function resetCraftChests()
  moveAll(S.craftIn, S.workshop)
end

local UNSTACKABLE = { ["computercraft:turtle_normal"] = true, ["minecraft:diamond_pickaxe"] = true }

local function craftStep(item, times)
  local r = Recipes.recipe(item, S.repl.modem)
  local batch = math.max(1, math.floor(64 / r.n))
  if r.final then batch = 1 end
  for i = 1, 9 do
    if r.grid[i] and UNSTACKABLE[r.grid[i]] then batch = 1 end
  end
  if UNSTACKABLE[item] then batch = 1 end
  while times > 0 do
    local t = math.min(times, batch)
    repl.step = Recipes.short(item) .. " x" .. t
    resetCraftChests()
    local cells = {}
    for cell = 1, 9 do
      local g = r.grid[cell]
      if g then
        local m = pullInto(cell, g, t)
        if m < t then resetCraftChests(); return false, "atolyede yetersiz: " .. Recipes.short(g) end
        cells[#cells + 1] = { cell = cell, count = t }
      end
    end
    local ok, why = crafterCall({ op = "craft", cells = cells }, 30)
    if not ok then resetCraftChests(); moveAll(S.craftOut, S.workshop); return false, why end
    if not r.final then moveAll(S.craftOut, S.workshop) end   -- son urun cikis sandiginda kalir
    times = times - t
  end
  return true
end

-- Yeni turtle'in programini diske yaz
local DISK_FILES = { "agent.lua", "lib/util.lua", "lib/config.lua", "lib/net.lua", "lib/blocks.lua", "lib/nav.lua" }

local function writeDisk()
  if not S.drive then return false, "disket surucusu ayarlanmadi" end
  local ok, mount = pcall(peripheral.call, S.drive, "getMountPath")
  if not ok or not mount then return false, "surucude disket yok" end
  for _, f in ipairs(DISK_FILES) do
    local src, dst = "/hivemind/" .. f, fs.combine(mount, "hivemind/" .. f)
    if not fs.exists(src) then return false, "karakolda dosya eksik: " .. f end
    if fs.exists(dst) then fs.delete(dst) end
    fs.makeDir(fs.getDir(dst))
    fs.copy(src, dst)
  end
  local f = fs.open(fs.combine(mount, "startup.lua"), "w")
  f.write(([[
-- Hivemind: yeni dogan turtle kurulumu (karakol %s)
local dir = fs.getDir(shell.getRunningProgram())
local src = fs.combine(dir, "hivemind")
local function copy(p)
  for _, n in ipairs(fs.list(p)) do
    local s = fs.combine(p, n)
    local d = "/hivemind/" .. s:sub(#src + 2)
    if fs.isDir(s) then fs.makeDir(d); copy(s)
    else if fs.exists(d) then fs.delete(d) end; fs.copy(s, d) end
  end
end
fs.makeDir("/hivemind")
copy(src)
local f = fs.open("/startup.lua", "w"); f.write('shell.run("/hivemind/agent.lua")'); f.close()
if not os.getComputerLabel() then os.setComputerLabel("hm-born-%s") end
shell.run("/hivemind/agent.lua")
]]):format(S.name, S.name))
  f.close()
  return true
end

local function doBirth()
  local ok, why = writeDisk()
  if not ok then return false, why end
  resetCraftChests()
  -- son urun (turtle) cikis sandiginda -> giris 1. slot; yakit -> 2. slot
  local out = peripheral.wrap(S.craftOut)
  local placed = false
  for slot, it in pairs(out.list()) do
    if not placed and it.name == "computercraft:turtle_normal" then
      local okp, m = pcall(out.pushItems, S.craftIn, slot, 1, 1)
      placed = okp and m == 1
    end
  end
  if not placed then return false, "uretilen turtle bulunamadi" end
  local fuel = 0
  for _, fc in ipairs(fuelChests()) do
    local src = peripheral.wrap(fc)
    for slot, it in pairs(src.list()) do
      if fuel < 16 and cfg.fuelItems[it.name] then
        local okf, m = pcall(src.pushItems, S.craftIn, slot, 16 - fuel, 2)
        if okf and m then fuel = fuel + m end
      end
    end
  end
  return crafterCall({ op = "birth", fuel = fuel }, 30)
end

local function replReady()
  if #S.workshop == 0 then return false, "atolye sandigi yok" end
  if not S.craftIn or not S.craftOut then return false, "uretim sandiklari ayarlanmadi" end
  if not S.drive then return false, "disket surucusu ayarlanmadi" end
  if not S.birth then return false, "dogum hucresi ayarlanmadi" end
  if #furnaces() == 0 then return false, "firin yok" end
  if not crafter then return false, "crafter bagli degil" end
  return true
end

local function replLoop()
  while true do
    if not S.repl.on then
      repl.state = "kapali"
    else
      local ok, why = replReady()
      if not ok then
        repl.state = "kurulum eksik: " .. why
      elseif S.repl.built >= S.repl.max then
        repl.state = "limit doldu (" .. S.repl.built .. "/" .. S.repl.max .. ")"
      else
        local steps, missing, smelt = Recipes.plan(Recipes.FINAL, workshopStock(), S.repl.modem)
        repl.missing, repl.smelt = missing, smelt
        if next(missing) then
          repl.state = "malzeme bekliyor"
        elseif next(smelt) then
          repl.state = "eritiliyor"
        else
          repl.state = "uretiliyor"
          repl.err = nil
          local okc, whyc = true, nil
          for _, st in ipairs(steps) do
            okc, whyc = craftStep(st.item, st.times)
            if not okc then break end
          end
          if okc then
            repl.state = "dogum"
            okc, whyc = doBirth()
          end
          repl.step = nil
          if okc then
            S.repl.built = S.repl.built + 1
            save()
            repl.state = "yeni turtle dogdu (" .. S.repl.built .. "/" .. S.repl.max .. ")"
            print("Yeni turtle uretildi! (" .. S.repl.built .. "/" .. S.repl.max .. ")")
            os.sleep(20)   -- yeni turtle'in dogum hucresinden ayrilmasini bekle
          else
            repl.err = whyc
            repl.state = "hata"
            os.sleep(10)
          end
        end
      end
    end
    os.sleep(5)
  end
end

---------------------------------------------------------------- kontrolcu
local function shortMap(t)
  local r = {}
  for k, v in pairs(t or {}) do r[Recipes.short(k)] = v end
  return r
end

local function announce()
  if not S.name or not S.dock then return end
  local pts = {}
  for _, p in ipairs(S.points) do
    pts[#pts + 1] = { id = p.id, type = p.type, pos = p.pos, side = p.side, stock = p.stock }
  end
  local msg = {
    t = "station", name = S.name, dock = S.dock, dir = S.dir, points = pts, status = status, birth = S.birth,
    repl = { on = S.repl.on, modem = S.repl.modem, max = S.repl.max, built = S.repl.built, state = repl.state,
      step = repl.step, err = repl.err, missing = shortMap(repl.missing), smelt = shortMap(repl.smelt) },
  }
  if controller then net.send(controller, msg) else net.broadcast(msg) end
end

local function applyCmd(msg)
  if msg.repl ~= nil then S.repl.on = msg.repl and true or false end
  if msg.modem and Recipes.MODEMS[msg.modem] then S.repl.modem = msg.modem end
  if tonumber(msg.max) then S.repl.max = math.floor(tonumber(msg.max)) end
  if msg.resetBuilt then S.repl.built = 0 end
  save()
  announce()
end

local function netLoop()
  while true do
    local id, msg = net.receive()
    if type(msg) == "table" then
      if msg.t == "hello_req" and not msg.station then
        controller = id
        announce()
      elseif msg.t == "crafter_hello" and msg.station == S.name then
        if crafter ~= id then print("Crafter baglandi: #" .. id) end
        crafter = id
        net.send(id, { t = "crafter_ok", station = S.name })
      elseif msg.t == "cft_ack" and id == crafter then
        acks[msg.id] = msg
      elseif msg.t == "station_cmd" and id == controller and msg.name == S.name then
        applyCmd(msg)
      end
    end
  end
end

local function workLoop()
  while true do
    local ok, err = pcall(sortTick)
    if not ok then status.warn = tostring(err) end
    ok, err = pcall(stockWorkshop)
    if not ok then status.warn = tostring(err) end
    ok, err = pcall(furnaceTick)
    if not ok then status.warn = tostring(err) end
    if not controller then controller = rednet.lookup(cfg.protocol, cfg.controllerHost) end
    announce()
    os.sleep(3)
  end
end

---------------------------------------------------------------- komut satiri
local HELP = [[
name <ad> / dock <x y z> / dir <yon>
chests                        bagli sandiklar ve rolleri
point add fuel|deposit <x> <y> <z> <up|down> <sandik>
point del <id>     points     status
-- cogalma --
role <sandik> workshop|none   atolye sandigi
crafter in|out <sandik>       crafter'in onu / ustu
drive <ad>                    disket surucusu
birth <x> <y> <z>             crafter'in alti
repl on|off | modem ender|wireless | max <n>
repl status | repl reset      exit]]

local function dockObj()
  return { pos = S.dock, dir = S.dir }
end

local function needInv(name)
  if not name or not isInventory(name) then error("sandik bulunamadi: " .. tostring(name) .. " ('chests' ile bakin)", 0) end
end

local CMDS = {}
CMDS.help = function() print(HELP) end
CMDS.name = function(a) S.name = a[1]; save(); print("Tamam") end
CMDS.dock = function(a)
  local x, y, z = tonumber(a[1]), tonumber(a[2]), tonumber(a[3])
  if not (x and y and z) then error("dock <x> <y> <z>", 0) end
  S.dock = { x = x, y = y, z = z }
  save(); print("Tamam")
end
CMDS.dir = function(a)
  local d = U.parseDir(a[1])
  if not d then error("yon: north/east/south/west", 0) end
  S.dir = d
  save(); print("Tamam")
end
CMDS.chests = function()
  for _, n in ipairs(inventories()) do
    local inv = peripheral.wrap(n)
    local used = 0
    for _ in pairs(inv.list()) do used = used + 1 end
    print(("%-24s %-14s %d/%d"):format(n, roleOf(n) or "genel depo", used, inv.size()))
  end
end
CMDS.point = function(a)
  if a[1] == "add" then
    local kind = a[2]
    if kind ~= "fuel" and kind ~= "deposit" then error("tur: fuel | deposit", 0) end
    local x, y, z = tonumber(a[3]), tonumber(a[4]), tonumber(a[5])
    local side, chest = a[6], a[7]
    if not (x and y and z) or (side ~= "up" and side ~= "down") or not chest then
      error("point add fuel|deposit <x> <y> <z> <up|down> <sandik>", 0)
    end
    if not S.dock then error("once dock ayarlayin", 0) end
    needInv(chest)
    if roleOf(chest) then error("bu sandigin zaten bir rolu var: " .. roleOf(chest), 0) end
    local pos = { x = x, y = y, z = z }
    local j, why = Outpost.laneIndex(dockObj(), pos)
    if not j then error(why, 0) end
    S.points[#S.points + 1] = { id = S.nextId, type = kind, pos = pos, side = side, chest = chest }
    S.nextId = S.nextId + 1
    save(); announce()
    print("Nokta eklendi (serit " .. j .. ")")
  elseif a[1] == "del" then
    local id = tonumber(a[2])
    for i, p in ipairs(S.points) do
      if p.id == id then table.remove(S.points, i); save(); announce(); print("Silindi"); return end
    end
    error("nokta yok", 0)
  else
    error("point add|del", 0)
  end
end
CMDS.points = function()
  for _, p in ipairs(S.points) do
    print(("#%d %-7s %s %s %s%s"):format(p.id, p.type, U.key(p.pos), p.side, p.chest,
      p.stock and ("  yakit:" .. p.stock) or ""))
  end
end
CMDS.role = function(a)
  local chest, role = a[1], a[2]
  needInv(chest)
  for i, w in ipairs(S.workshop) do if w == chest then table.remove(S.workshop, i) end end
  if role == "workshop" then
    if roleOf(chest) then error("bu sandigin zaten bir rolu var: " .. roleOf(chest), 0) end
    S.workshop[#S.workshop + 1] = chest
  elseif role ~= "none" then
    error("role <sandik> workshop|none", 0)
  end
  save(); print("Tamam")
end
CMDS.crafter = function(a)
  local which, chest = a[1], a[2]
  if which ~= "in" and which ~= "out" then error("crafter in|out <sandik>", 0) end
  needInv(chest)
  local r = roleOf(chest)
  if r and r ~= "uretim giris" and r ~= "uretim cikis" then error("bu sandigin zaten bir rolu var: " .. r, 0) end
  if which == "in" then S.craftIn = chest else S.craftOut = chest end
  save(); print("Tamam")
end
CMDS.drive = function(a)
  if not a[1] or not hasType(a[1], "drive") then error("disket surucusu bulunamadi: " .. tostring(a[1]), 0) end
  S.drive = a[1]
  save(); print("Tamam")
end
CMDS.birth = function(a)
  local x, y, z = tonumber(a[1]), tonumber(a[2]), tonumber(a[3])
  if not (x and y and z) then error("birth <x> <y> <z>", 0) end
  if not S.dock then error("once dock ayarlayin", 0) end
  local pos = { x = x, y = y, z = z }
  local j, why = Outpost.laneIndex(dockObj(), pos)
  if not j then error("dogum hucresi seride bitisik olmali: " .. why, 0) end
  for _, p in ipairs(S.points) do if U.eq(p.pos, pos) then error("bu hucre bir nokta", 0) end end
  S.birth = pos
  save(); announce(); print("Tamam (serit " .. j .. ")")
end
CMDS.repl = function(a)
  local sub = a[1]
  if sub == "on" or sub == "off" then applyCmd({ repl = (sub == "on") }); print("Cogalma " .. (sub == "on" and "ACIK" or "KAPALI"))
  elseif sub == "modem" then
    if not Recipes.MODEMS[a[2] or ""] then error("modem ender|wireless", 0) end
    applyCmd({ modem = a[2] }); print("Tamam")
  elseif sub == "max" then
    if not tonumber(a[2]) then error("repl max <n>", 0) end
    applyCmd({ max = a[2] }); print("Tamam")
  elseif sub == "reset" then applyCmd({ resetBuilt = true }); print("Sayac sifirlandi")
  else
    local ok, why = replReady()
    print(("Cogalma: %s  modem: %s  uretilen: %d/%d"):format(S.repl.on and "ACIK" or "KAPALI", S.repl.modem, S.repl.built, S.repl.max))
    print("Durum: " .. repl.state .. (repl.step and ("  adim: " .. repl.step) or ""))
    if not ok then printError("Kurulum: " .. why) end
    if repl.err then printError("Son hata: " .. repl.err) end
    local m = {}
    for k, v in pairs(repl.missing) do m[#m + 1] = Recipes.short(k) .. "=" .. v end
    if #m > 0 then print("Eksik: " .. table.concat(m, " ")) end
    m = {}
    for k, v in pairs(repl.smelt) do m[#m + 1] = Recipes.short(k) .. "=" .. v end
    if #m > 0 then print("Eritilecek: " .. table.concat(m, " ")) end
  end
end
CMDS.status = function()
  print("Karakol: " .. tostring(S.name) .. "  dock: " .. (S.dock and U.key(S.dock) or "-") .. " " .. U.dirName(S.dir))
  print("Kontrolcu: " .. tostring(controller) .. "  crafter: " .. tostring(crafter))
  print(("Yakit stogu: %d   Genel depo: %d/%d bos slot"):format(status.fuel, status.storageFree, status.storageSlots))
  print(("Bekleyen: %d   Tasinan toplam: %d"):format(status.pending, status.moved))
  print("Cogalma: " .. repl.state)
  if status.warn then printError("Uyari: " .. status.warn) end
end

local running = true
CMDS.exit = function() running = false end

local function shellLoop()
  print("Karakol sunucusu. 'help' yazin.")
  local history = {}
  while running do
    term.setTextColor(colors.orange)
    write("karakol> ")
    term.setTextColor(colors.white)
    local line = read(nil, history)
    if line and line ~= "" then
      history[#history + 1] = line
      local args = U.split(line)
      local c = table.remove(args, 1)
      local f = CMDS[c]
      if not f then printError("Bilinmeyen komut. 'help'")
      else
        local ok, err = pcall(f, args)
        if not ok then printError(tostring(err)) end
      end
    end
  end
end

---------------------------------------------------------------- baslangic
term.clear()
term.setCursorPos(1, 1)
print("== HIVEMIND KARAKOL #" .. os.getComputerID() .. " ==")
load()
net.open()
if not S.name then print("Ilk kurulum: name, dock, dir, point add ... komutlari") end
if S.name then net.broadcast({ t = "hello_req", station = S.name }) end
parallel.waitForAny(shellLoop, netLoop, workLoop, replLoop)
