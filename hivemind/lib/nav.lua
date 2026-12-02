-- Turtle navigasyonu: GPS konum, yon takibi, kazarak/kazmadan hareket ve tarama.
-- Her hareketten sonra on/ust/alt bloklar incelenip Nav.report ile bildirilir,
-- boylece kontrolcu 3 boyutlu haritayi olusturur.
local U = require("lib.util")
local cfg = require("lib.config")

local Nav = {
  pos = nil,
  dir = 0,
  canDig = true,   -- loaderlar kazamaz
  moves = 0,
  seen = {},       -- kisa sureli blok onbellegi (damar takibi icin)
  seenCount = 0,
}

-- Ajan tarafindan doldurulan kancalar
Nav.check = function() end            -- iptal kontrolu (hata firlatabilir)
Nav.report = function(p, name) end    -- harita bildirimi
Nav.afterMove = function() end        -- envanter/yakit bakimi
Nav.beforeDig = function(name) end    -- kazmadan once (bos is slotunu sec)
Nav.onDig = function(name) end        -- kazdiktan sonra (dusen esyayi siniflandir)
Nav.onBlocked = function(target) end  -- baska bir turtle yolu kapatiyor (kontrolcuye bildir)
Nav.pollYield = function() end        -- kontrolcu "yol ver" dediyse burada yapilir

local DIR_FILE = "/hivemind/.dir"

local function saveDir()
  local f = fs.open(DIR_FILE, "w")
  if f then f.write(tostring(Nav.dir)); f.close() end
end

local function loadDir()
  if not fs.exists(DIR_FILE) then return nil end
  local f = fs.open(DIR_FILE, "r")
  local d = tonumber(f.readAll())
  f.close()
  return d
end

local function isTurtle(name)
  return name ~= nil and name:find("computercraft:turtle", 1, true) ~= nil
end
Nav.isTurtle = isTurtle

local function isProtected(name)
  return U.matchAny(name, cfg.protectedPatterns)
end

---------------------------------------------------------------- karakol zemini
-- Kontrolcu sunuculu karakollarin zemin bolgelerini gonderir: { {y,x,z,r}, ... }.
-- Bolgedeki (y katmaninda, x,z'ye r uzakliktaki) hucrelere girilmez ve kazilmaz;
-- sadece (x,z) sutunu (dock'un alti, delik) gecilebilir.
Nav.floors = {}
local FLOOR_FILE = "/hivemind/floors.txt"

function Nav.setFloors(list)
  Nav.floors = type(list) == "table" and list or {}
  local f = fs.open(FLOOR_FILE, "w")
  if f then f.write(textutils.serialize(Nav.floors)); f.close() end
end

function Nav.loadFloors()
  if not fs.exists(FLOOR_FILE) then return end
  local f = fs.open(FLOOR_FILE, "r")
  local d = textutils.unserialize(f.readAll())
  f.close()
  if type(d) == "table" then Nav.floors = d end
end

local function floorZone(f, x, z)
  return math.abs(x - f.x) <= f.r and math.abs(z - f.z) <= f.r
end

-- Hucre zemin bolgesinde mi (delik haric)?
function Nav.isFloor(p)
  for _, f in ipairs(Nav.floors) do
    if p.y == f.y and floorZone(f, p.x, p.z) and not (p.x == f.x and p.z == f.z) then return true end
  end
  return false
end

-- Eksen sirasiyla a'dan t'ye giderken zemin katmani deligin disindan gecilecekse o zemini dondur
local function floorCrossing(a, t, order)
  if a.y == t.y then return nil end
  local yi = order:find("y") or 1
  local xi, zi = order:find("x") or 4, order:find("z") or 4
  local cx = (xi < yi) and t.x or a.x
  local cz = (zi < yi) and t.z or a.z
  local lo, hi = math.min(a.y, t.y), math.max(a.y, t.y)
  for _, f in ipairs(Nav.floors) do
    if lo <= f.y and hi >= f.y and floorZone(f, cx, cz) and not (cx == f.x and cz == f.z) then return f end
  end
  return nil
end

function Nav.remember(p, name)
  local k = U.key(p)
  if Nav.seen[k] == nil then
    Nav.seenCount = Nav.seenCount + 1
    if Nav.seenCount > 4000 then Nav.seen = {}; Nav.seenCount = 0 end
  end
  Nav.seen[k] = name
  Nav.report(p, name)
end

-- m: "f" (on), "u" (ust), "d" (alt)
function Nav.offset(m, from, d)
  from = from or Nav.pos
  d = d or Nav.dir
  if m == "u" then return { x = from.x, y = from.y + 1, z = from.z } end
  if m == "d" then return { x = from.x, y = from.y - 1, z = from.z } end
  local v = U.DIRS[d % 4]
  return { x = from.x + v.x, y = from.y, z = from.z + v.z }
end

local API = {
  f = { move = turtle.forward, dig = turtle.dig, inspect = turtle.inspect, attack = turtle.attack },
  u = { move = turtle.up, dig = turtle.digUp, inspect = turtle.inspectUp, attack = turtle.attackUp },
  d = { move = turtle.down, dig = turtle.digDown, inspect = turtle.inspectDown, attack = turtle.attackDown },
}

-- Bir yonu incele, haritaya bildir. Gercek blok adini (veya nil) dondurur.
function Nav.look(m)
  local ok, data = API[m].inspect()
  local p = Nav.offset(m)
  local name = "air"
  if ok then name = isTurtle(data.name) and "air" or data.name end
  Nav.remember(p, name)
  return ok and data.name or nil, p
end

function Nav.scan()
  Nav.remember(Nav.pos, "air")
  Nav.look("f")
  Nav.look("u")
  Nav.look("d")
end

local function turn(right)
  if right then
    turtle.turnRight()
    Nav.dir = (Nav.dir + 1) % 4
  else
    turtle.turnLeft()
    Nav.dir = (Nav.dir + 3) % 4
  end
  saveDir()
end

function Nav.turnTo(d)
  d = d % 4
  local diff = (d - Nav.dir) % 4
  if diff == 1 then turn(true)
  elseif diff == 2 then turn(true); turn(true)
  elseif diff == 3 then turn(false) end
end

-- side: "left" | "right" | "both"
function Nav.scanSide(side)
  local d0 = Nav.dir
  if side == "left" or side == "both" then Nav.turnTo(d0 + 3); Nav.look("f") end
  if side == "right" or side == "both" then Nav.turnTo(d0 + 1); Nav.look("f") end
  Nav.turnTo(d0)
end

function Nav.fuel()
  local f = turtle.getFuelLevel()
  if f == "unlimited" then return math.huge end
  return f
end

-- Tek adim. Miner ise onundekini kazar; turtle'lari asla kazmaz, bekler.
function Nav.step(m)
  local A = API[m]
  local tries = 0
  local turtleWaits = 0
  local unloaded = 0
  if Nav.isFloor(Nav.offset(m)) then return false, "zemin" end
  while true do
    Nav.check()
    if Nav.fuel() <= 0 then return false, "fuel" end
    local moved, why = A.move()
    if moved then
      Nav.pos = Nav.offset(m)
      Nav.moves = Nav.moves + 1
      Nav.scan()
      Nav.afterMove()
      return true
    end
    tries = tries + 1
    if tries > cfg.moveRetries then return false, "stuck" end
    -- ondeki chunk yuklu degil (CC: "Cannot leave loaded world"): loader yetisebilir, biraz bekle
    if type(why) == "string" and why:lower():find("loaded") then
      unloaded = unloaded + 1
      if unloaded > 20 then return false, "yuklu olmayan chunk" end
      os.sleep(0.5)
    end
    local has, data = A.inspect()
    if has then
      if isTurtle(data.name) then
        turtleWaits = turtleWaits + 1
        -- 3 sn takildiysak ve sonra her 5 sn'de bir kontrolcuye bildir
        if not Nav.yielding and (turtleWaits == 6 or (turtleWaits > 6 and turtleWaits % 10 == 6)) then
          Nav.onBlocked(Nav.offset(m))
        end
        if not Nav.yielding then Nav.pollYield() end
        os.sleep(0.5)
      elseif Nav.canDig and not isProtected(data.name) then
        Nav.beforeDig(data.name)
        if A.dig() then Nav.onDig(data.name) else os.sleep(0.4) end
      else
        Nav.remember(Nav.offset(m), data.name)
        if Nav.canDig then return false, "protected" end
        -- loader: dusen kum/cakil olabilir, biraz bekle
        if tries > 6 then return false, "blocked" end
        os.sleep(0.5)
      end
    else
      A.attack()
      os.sleep(0.3)
    end
  end
end

function Nav.stepTo(p)
  local dy = p.y - Nav.pos.y
  if dy == 1 and p.x == Nav.pos.x and p.z == Nav.pos.z then return Nav.step("u") end
  if dy == -1 and p.x == Nav.pos.x and p.z == Nav.pos.z then return Nav.step("d") end
  local d = U.dirFromDelta(p.x - Nav.pos.x, p.z - Nav.pos.z)
  if not d or dy ~= 0 then return false, "notadjacent" end
  Nav.turnTo(d)
  return Nav.step("f")
end

-- Eksen eksen hedefe git. Inerken once Y, cikarken en son Y.
local function rawGoTo(t, order)
  if not order then order = (t.y < Nav.pos.y) and "yxz" or "xzy" end
  local lastWhy
  for _ = 1, 3 do
    for c in order:gmatch(".") do
      while Nav.pos[c] ~= t[c] do
        local ok, why
        if c == "y" then
          ok, why = Nav.step(t.y > Nav.pos.y and "u" or "d")
        else
          local d
          if c == "x" then d = (t.x > Nav.pos.x) and 1 or 3
          else d = (t.z > Nav.pos.z) and 2 or 0 end
          Nav.turnTo(d)
          ok, why = Nav.step("f")
        end
        if not ok then
          lastWhy = why
          if why == "fuel" then return false, why end
          break
        end
      end
    end
    if U.eq(Nav.pos, t) then return true end
  end
  return false, lastWhy or "unreachable"
end

-- Karakol zemini varsa zemin katmanini sadece delikten (dock sutunu) gec:
-- bulundugun katta deligin sutununa git, sutundan hedefin katina gec, sonra hedefe.
function Nav.goTo(t, order)
  if not order then order = (t.y < Nav.pos.y) and "yxz" or "xzy" end
  local f = floorCrossing(Nav.pos, t, order)
  if not f or Nav.isFloor(t) then return rawGoTo(t, order) end
  local ok, why = rawGoTo({ x = f.x, y = Nav.pos.y, z = f.z }, "xzy")
  if not ok then return false, why end
  ok, why = rawGoTo({ x = f.x, y = t.y, z = f.z }, "y")
  if not ok then return false, why end
  return rawGoTo(t, "xzy")
end

-- Kontrolcunun A* ile hesapladigi yolu izle (loaderlar icin, kazmadan)
function Nav.followPath(path)
  local start = 1
  for i = #path, 1, -1 do
    if U.eq(path[i], Nav.pos) then start = i + 1; break end
  end
  for i = start, #path do
    local p = path[i]
    if U.manhattan(p, Nav.pos) ~= 1 then return false, "offpath" end
    local ok, why = Nav.stepTo(p)
    if not ok then return false, why end
  end
  return true
end

local function A_dig(m)
  local has, data = API[m].inspect()
  if not has then return true end
  if API[m].dig() then Nav.onDig(data.name); local h2 = API[m].inspect(); return not h2 end
  return false
end

-- Yol ver: yan/ust/alt bir cebe cekil, diger turtle eski hucremizden gecince geri don.
-- avoid: yol istedigimiz turtle'in konumu (o eksene dik bir cep tercih edilir)
function Nav.yield(avoid)
  if Nav.yielding then return false end
  Nav.yielding = true
  local ok, why = pcall(function()
    local d0, home = Nav.dir, U.copyPos(Nav.pos)
    local vertical = avoid and avoid.x == home.x and avoid.z == home.z
    -- aday cepler: hat yataysa once ust/alt, dikeyse once yanlar
    local cands = vertical and { "L", "R", "B", "F", "u", "d" } or { "u", "d", "L", "R" }
    local function dirOf(c)
      if c == "L" then return (d0 + 3) % 4 elseif c == "R" then return (d0 + 1) % 4
      elseif c == "B" then return (d0 + 2) % 4 elseif c == "F" then return d0 end
    end
    local function cellOf(c)
      if c == "u" or c == "d" then return Nav.offset(c) end
      return Nav.offset("f", nil, dirOf(c))
    end
    local used
    for _, c in ipairs(cands) do
      local p = cellOf(c)
      if not (avoid and U.eq(p, avoid)) and not Nav.isFloor(p) then
        local m = (c == "u" or c == "d") and c or "f"
        if m == "f" then Nav.turnTo(dirOf(c)) end
        local has, data = API[m].inspect()
        local free = not has
        if has and Nav.canDig and not isTurtle(data.name) and not isProtected(data.name) then
          free = A_dig(m)
        end
        if free and API[m].move() then
          Nav.pos = p
          used = c
          break
        end
      end
    end
    if not used then Nav.turnTo(d0); return false, "cekilecek yer yok" end
    -- eski hucreyi izle: bir turtle girip cikinca ya da 15 sn bos kalinca geri don
    local backM, backDir
    if used == "u" then backM = "d" elseif used == "d" then backM = "u" else backM = "f"; backDir = (dirOf(used) + 2) % 4 end
    if backDir then Nav.turnTo(backDir) end
    local saw, t0 = false, os.clock()
    while os.clock() - t0 < 30 do
      local has, data = API[backM].inspect()
      local occ = has and isTurtle(data.name)
      if occ then saw = true end
      if (saw and not has) or (not saw and os.clock() - t0 > 15) then break end
      os.sleep(0.5)
    end
    -- geri don
    for _ = 1, 60 do
      if API[backM].move() then Nav.pos = home; break end
      os.sleep(0.5)
    end
    Nav.turnTo(d0)
    return U.eq(Nav.pos, home)
  end)
  Nav.yielding = false
  if not ok then error(why, 0) end
  return why
end

function Nav.locate(timeout)
  local x, y, z = gps.locate(timeout or 3)
  if not x then return nil end
  return { x = math.floor(x + 0.5), y = math.floor(y + 0.5), z = math.floor(z + 0.5) }
end

-- GPS ile konum, bir adim atarak yon belirle
function Nav.calibrate()
  local p = Nav.locate(4)
  if not p then return false, "GPS sinyali yok" end
  Nav.pos = p
  if Nav.fuel() <= 0 then
    local d = loadDir()
    if d then Nav.dir = d; return true, "yakit yok, kayitli yon kullanildi" end
    return false, "yakit yok: envantere komur koyun"
  end
  local blockers = {}
  -- yon henuz bilinmiyor: zemin katmanindaysak (delikte) yanlari hic kazma
  local floorLayer = false
  for _, f in ipairs(Nav.floors) do
    if p.y == f.y and math.abs(p.x - f.x) <= f.r + 1 and math.abs(p.z - f.z) <= f.r + 1 then floorLayer = true end
  end
  for _ = 1, 4 do
    local moved = turtle.forward()
    if not moved then
      local has, data = turtle.inspect()
      if has then
        if Nav.canDig and not isTurtle(data.name) and not isProtected(data.name)
          and not floorLayer then
          local dug, why = turtle.dig()
          if dug then moved = turtle.forward()
          else blockers[#blockers + 1] = "kazilamadi (" .. tostring(why) .. ")" end
        else
          blockers[#blockers + 1] = U.short(data.name)
        end
      end
    end
    if moved then
      local p2 = Nav.locate(4)
      if not p2 then
        if not turtle.back() then return false, "GPS sinyali kayboldu" end
        return false, "GPS sinyali yok"
      end
      local d = U.dirFromDelta(p2.x - p.x, p2.z - p.z)
      if turtle.back() then Nav.pos = p else Nav.pos = p2 end
      if d then
        Nav.dir = d
        saveDir()
        return true
      end
    end
    turtle.turnRight()
  end
  local d = loadDir()
  if d then Nav.dir = d; return true, "kayitli yon kullanildi" end
  if #blockers > 0 then
    return false, "yon belirlenemedi, dort yan kapali: " .. table.concat(blockers, ", ") .. " (kazma takili mi?)"
  end
  return false, "yon belirlenemedi (hareket edemedi)"
end

return Nav
