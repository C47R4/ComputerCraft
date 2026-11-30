-- Birim mantigi (kontrolcuda calisir). Iki tur birim vardir:
--   solo : tek bir miner turtle. Kendi tunelini kazar, damarlari kendisi takip eder.
--   group: asagidaki formasyon (en az 1 miner + 1 loader: lider ve M zorunlu).
-- Gruplar bir Suru (lib/swarm.lua) icinde ust uste katmanlar halinde birlikte ilerleyebilir.
--
-- Formasyon (rota yonune gore; f = ileri, r = saga):
--
--            [leader]            f= 0
--     [L1]    [M]    [R1]        f=-1   (M = ana loader, liderden asla ayrilmaz)
--  [L2]       [S1]      [R2]     f=-2   (S1, S2 = yedek loaderlar)
-- [L3]        [S2]         [R3]  f=-3
--
-- Yan kollar r = +-i*spread konumunda. spread=1 iken suru 7 blok genisliginde
-- kesintisiz bir koridor kazar; loaderlar (kazamaz) bu koridorda serbestce gezer.
local U = require("lib.util")
local cfg = require("lib.config")
local Map = require("lib.map")
local Blocks = require("lib.blocks")
local Outpost = require("lib.outpost")

local Unit = {}
Unit.__index = Unit

Unit.SLOTS = { "leader", "L1", "L2", "L3", "R1", "R2", "R3", "M", "S1", "S2" }
Unit.MINERS = { "leader", "L1", "L2", "L3", "R1", "R2", "R3" }
Unit.WINGS = { "L1", "L2", "L3", "R1", "R2", "R3" }
Unit.LOADERS = { "M", "S1", "S2" }
Unit.SPARES = { "S1", "S2" }
local IS_LOADER = { M = true, S1 = true, S2 = true }
Unit.IS_LOADER = IS_LOADER

local function inBox(p, b)
  return p.x >= b.x1 and p.x <= b.x2 and p.z >= b.z1 and p.z <= b.z2
end

function Unit.new(ctl, name, kind, data)
  local self = setmetatable({}, Unit)
  self.ctl = ctl
  self.name = name
  self.kind = kind or (data and data.kind) or "group"
  self.parent = data and data.parent or nil   -- bagli oldugu surunun adi
  self.outpost = data and data.outpost or nil -- bagli oldugu karakolun adi
  self.resumeS = data and data.resumeS or nil -- eve donmeden onceki ilerleme (devam icin)
  self.grown = data and data.grown or nil     -- karakol buyumesiyle kurulan solo
  self.cfg = U.copy(cfg.swarmDefaults)
  self.slots = {}
  self.state = "idle"
  self.origin = nil
  self.heading = nil
  self.s, self.d = 0, 0
  self.ops = {}
  self.busy = {}
  self.queue = {}
  self.queued = {}
  self.stats = { veins = 0, skipped = 0, steps = 0 }
  self.msg = ""
  self.autoStart = false
  self.lastFeed = 0
  self.offlineSince = nil
  if data then
    U.merge(self.cfg, data.cfg)
    self.slots = data.slots or {}
    self.origin = data.origin
    self.heading = data.heading
    self.s, self.d = data.s or 0, data.d or 0
    self.stats = data.stats or self.stats
    local st = data.state or "idle"
    if st == "mining" or st == "deploying" or st == "recalling" or st == "error" then st = "paused" end
    self.state = st
    self.msg = "Kontrolcu yeniden basladi"
  end
  return self
end

function Unit:serialize()
  return {
    kind = self.kind, parent = self.parent, outpost = self.outpost, resumeS = self.resumeS, grown = self.grown,
    cfg = self.cfg, slots = self.slots, origin = self.origin, heading = self.heading,
    s = self.s, d = self.d, state = self.state, stats = self.stats,
  }
end

function Unit:slotList()
  if self.kind == "solo" then return { "leader" } end
  return Unit.SLOTS
end

-- Calisabilir mi? (solo: 1 miner; grup: en az 1 miner + 1 loader -> lider ve M dolu)
function Unit:validate()
  local leader, M = self:member("leader"), self:member("M")
  if not leader then return false, "lider (miner) atanmamis: ATA ile bir miner atayin" end
  if leader.kind == "loader" then return false, "lider bir miner olmali" end
  if self.kind == "solo" then return true end
  if not M then return false, "grup icin en az 1 loader (M) gerekli: ATA ile M slotuna loader atayin" end
  if M.kind ~= "loader" then return false, "M bir loader olmali" end
  return true
end

---------------------------------------------------------------- geometri
function Unit:offset(slot)
  local sp = self.cfg.spread or 1
  if slot == "leader" then return 0, 0 end
  if slot == "M" then return -1, 0 end
  if slot == "S1" then return -2, 0 end
  if slot == "S2" then return -3, 0 end
  local side, i = slot:sub(1, 1), tonumber(slot:sub(2))
  return -i, (side == "L" and -1 or 1) * i * sp
end

function Unit:basis()
  local h = U.DIRS[self.heading]
  return h.x, h.z, -h.z, h.x   -- ileri(x,z), sag(x,z)
end

function Unit:worldPos(fwd, lat)
  local hx, hz, rx, rz = self:basis()
  return {
    x = self.origin.x + hx * fwd + rx * lat,
    y = self.origin.y,
    z = self.origin.z + hz * fwd + rz * lat,
  }
end

function Unit:slotPos(slot, s, d)
  local f, r = self:offset(slot)
  return self:worldPos((s or self.s) + f, (d or self.d) + r)
end

-- dunya -> rota koordinati (s = rota boyunca, d = yanal, dy = yukseklik)
function Unit:toLocal(p)
  local hx, hz, rx, rz = self:basis()
  local dx, dz = p.x - self.origin.x, p.z - self.origin.z
  return dx * hx + dz * hz, dx * rx + dz * rz, p.y - self.origin.y
end

function Unit:sideScan(slot)
  if self.kind == "solo" then return "both" end
  if (self.cfg.spread or 1) > 1 and slot ~= "leader" and not IS_LOADER[slot] then return "both" end
  if slot == "L3" then return "left" end
  if slot == "R3" then return "right" end
  return nil
end

---------------------------------------------------------------- yardimcilar
function Unit:member(slot)
  local id = self.slots[slot]
  return id and self.ctl.members[id] or nil
end

function Unit:log(msg) self.ctl.log("[" .. self.name .. "] " .. msg) end

function Unit:setState(st, msg)
  self.state = st
  if msg then self.msg = msg; self:log(msg) end
  self.ctl.dirty = true
end

function Unit:issue(slot, op, params)
  local m = self:member(slot)
  if not m then return nil end
  return self.ctl.command(m, op, params)
end

function Unit:path(m, target, max, avoid)
  return self.ctl.path(m.pos, target, max, avoid and m.id or nil)
end

-- Loaderi hedefe gotur; takilirsa yeni yolla (diger turtle'lardan kacinarak) tekrar dene.
-- Donus: true | false | nil (iptal)
function Unit:moveLoader(ls, target, face, st, timeout, tries, avoidFirst)
  local m = self:member(ls)
  if not (U.online(m) and m.pos) then return false end
  local deadline = U.now() + (timeout or 900)
  for attempt = 1, (tries or 4) do
    if U.eq(m.pos, target) then return true end
    local path = self:path(m, target, 40000, avoidFirst or attempt > 1)
    local id = self.ctl.command(m, "goto", { pos = target, path = path, face = face })
    local ok, _, why = self:waitAll({ [ls] = id }, math.max(30, deadline - U.now()), st)
    if why == "interrupted" then return nil end
    if ok and m.lastOk ~= false and U.eq(m.pos, target) then return true end
    if U.now() > deadline then break end
    os.sleep(1 + attempt)
  end
  return U.eq(m.pos, target)
end

-- ids: slot -> komut id. Hepsi bitene kadar bekle.
function Unit:waitAll(ids, timeout, st)
  st = st or self.state
  local deadline = U.now() + (timeout or self.cfg.stepTimeout)
  while true do
    local done, failed = true, {}
    for slot, id in pairs(ids) do
      local m = self:member(slot)
      if m then
        if (m.lastDone or 0) < id then done = false
        elseif m.lastDone == id and m.lastOk == false then failed[#failed + 1] = slot end
      end
    end
    if done then return true, failed end
    if self.state ~= st then return false, failed, "interrupted" end
    if U.now() > deadline then return false, failed, "timeout" end
    os.sleep(0.1)
  end
end

function Unit:onlineCount()
  local n, total = 0, 0
  for _, s in ipairs(self:slotList()) do
    if self.slots[s] then
      total = total + 1
      if U.online(self:member(s)) then n = n + 1 end
    end
  end
  return n, total
end

---------------------------------------------------------------- calisma dongusu
function Unit:run()
  while not self.deleted do
    local st = self.state
    local ok, err = pcall(function()
      if st == "deploying" then self:deploy()
      elseif st == "mining" then self:mineTick()
      elseif st == "recalling" then self:recall()
      else os.sleep(0.5) end
    end)
    if not ok then
      self:setState("error", "Hata: " .. tostring(err))
      os.sleep(1)
    end
  end
end

---------------------------------------------------------------- deploy
function Unit:pickEscort(p)
  local best, bd
  for _, s in ipairs(self.kind == "solo" and {} or Unit.MINERS) do
    local m = self:member(s)
    if U.online(m) and m.pos then
      local d = U.manhattan(m.pos, p)
      if not bd or d < bd then best, bd = s, d end
    end
  end
  return best
end

-- Kazamayan bir loaderi hedefe gotur. Bilinen hava uzerinden yol yoksa bir miner
-- (eskort) loaderin yanina gidip hedefe kadar tunel acar, sonra escHome(esc) noktasina doner.
-- Donus: true (ulasti) | false (ulasamadi, devam edilebilir) | nil, sebep (iptal)
function Unit:placeLoader(ls, target, face, st, escHome, avoid)
  local L = self:member(ls)
  if not (U.online(L) and L.pos) then
    if self.slots[ls] then self:log(ls .. " cevrimdisi, atlandi") end
    return false
  end
  local _, reached = self.ctl.path(L.pos, target, 40000, avoid and L.id or nil)
  if not reached then
    local esc = self:pickEscort(L.pos)
    if esc then
      self:log(esc .. " -> " .. ls .. " icin tunel aciyor")
      local e = self:member(esc)
      local i1 = self:issue(esc, "approach", { pos = L.pos })
      if not self:waitAll({ [esc] = i1 }, 900, st) then return nil, "eskort iptal" end
      local i2 = self:issue(esc, "goto", { pos = target })
      if not self:waitAll({ [esc] = i2 }, 900, st) then return nil, "eskort iptal" end
      if e.lastOk == false then self:log("eskort hedefe ulasamadi: " .. tostring(e.lastWhy)) end
      local i3 = self:issue(esc, "goto", { pos = escHome(esc), face = self.heading })
      if not self:waitAll({ [esc] = i3 }, 300, st) then return nil, "eskort iptal" end
    end
  end
  local ok = self:moveLoader(ls, target, face, st, 900, 4, avoid)
  if ok == nil then return nil, "loader iptal" end
  if not ok then self:log(ls .. " yerine ulasamadi: " .. tostring(L.lastWhy)) end
  return ok
end

---------------------------------------------------------------- konvoy
-- Uzun yolculukta birim tek sira halinde (tren gibi) ilerler: lider tuneli kazar, ana loader M hemen
-- arkasinda, digerleri ayni tunelden izler. Her turtle onundekinin biraktigi hucreye girer ve lider
-- en arkadakinden birkac bloktan fazla uzaklasmaz; boylece herkes loaderlarin yukledigi chunk'larda kalir.
local function axisPath(from, to, order)
  local p, cur = {}, { x = from.x, y = from.y, z = from.z }
  for c in order:gmatch(".") do
    while cur[c] ~= to[c] do
      cur[c] = cur[c] + ((to[c] > cur[c]) and 1 or -1)
      p[#p + 1] = { x = cur.x, y = cur.y, z = cur.z }
    end
  end
  return p
end

local TRAIN_PRIORITY = { leader = 0, M = 1, S1 = 2, S2 = 3, L1 = 4, R1 = 5, L2 = 6, R2 = 7, L3 = 8, R3 = 9 }

-- opts.order: eksen sirasi; opts.approach: hedefe bu yonde (U.DIRS) duz bir son bolumle yaklas
function Unit:convoy(dest, st, opts)
  opts = opts or {}
  local leader = self:member("leader")
  if not (U.online(leader) and leader.pos) then return false, "lider cevrimici degil" end
  local P0 = U.copyPos(leader.pos)
  local order = opts.order or ((dest.y < P0.y) and "yxz" or "xzy")
  local path
  if opts.approach then
    -- hedefe arkadan, duz bir hatla yaklas (trendekiler liderin arkasinda kalsin);
    -- yaklasma noktasi 2 blok yanda, boylece yol son hatla cakismaz
    local h = U.DIRS[opts.approach]
    local rx, rz = -h.z, h.x
    local back = 14
    local w2 = { x = dest.x - h.x * back, y = dest.y, z = dest.z - h.z * back }
    local w1 = { x = w2.x + rx * 2, y = w2.y, z = w2.z + rz * 2 }
    path = axisPath(P0, w1, order)
    for _, c in ipairs(axisPath(w1, w2, "xzy")) do path[#path + 1] = c end
    for _, c in ipairs(axisPath(w2, dest, "xzy")) do path[#path + 1] = c end
  else
    path = axisPath(P0, dest, order)
  end
  -- tekrar eden hucre varsa aradaki donguyu sil (her hucre yolda bir kez)
  do
    local clean, at = {}, { [U.key(P0)] = 0 }
    for _, c in ipairs(path) do
      local k = U.key(c)
      if at[k] then
        for j = #clean, at[k] + 1, -1 do at[U.key(clean[j])] = nil; clean[j] = nil end
      else
        clean[#clean + 1] = c
        at[k] = #clean
      end
    end
    path = clean
  end
  if #path == 0 then return true end
  local train = {}
  for _, slot in ipairs(self:slotList()) do
    local m = self:member(slot)
    if slot ~= "leader" and U.online(m) and m.pos then train[#train + 1] = slot end
  end
  -- loaderlar liderin hemen arkasinda (yuklu alani onden tasirlar, yerlerine ilk onlar gecer)
  table.sort(train, function(a, b) return TRAIN_PRIORITY[a] < TRAIN_PRIORITY[b] end)
  table.insert(train, 1, "leader")
  local n, B = #train, 4
  local idx = { leader = 0 }
  self:log(("Konvoy: %d turtle, %d blok -> %s"):format(n, #path, U.key(dest)))
  local stall = 0
  while true do
    -- lider, en geride kalandan en fazla n+B blok onde olabilir
    local minIdx = math.huge
    for _, slot in ipairs(train) do
      if U.online(self:member(slot)) then minIdx = math.min(minIdx, idx[slot] or -1) end
    end
    local lead = math.min(#path, (idx.leader or 0) + B, minIdx + n + B)
    local ids, prev = {}, nil
    for i, slot in ipairs(train) do
      local m = self:member(slot)
      local target
      if i == 1 then target = lead else target = math.min(lead - (i - 1), (idx[prev] or -1) - 1) end
      prev = slot
      if U.online(m) and m.pos and target >= 0 then
        local cur = idx[slot]
        if cur == nil or target > cur then
          local seg = {}
          for j = (cur or 0) + 1, target do seg[#seg + 1] = path[j] end
          local tpos = (target == 0) and P0 or path[target]
          if cur == nil then
            if IS_LOADER[slot] then
              local pre, reached = self:path(m, P0, 8000, true)
              if reached then
                for _, c in ipairs(seg) do pre[#pre + 1] = c end
                ids[slot] = self.ctl.command(m, "goto", { pos = tpos, path = pre })
              else
                -- bilinen yol yok: acik alanda kazmadan dogrudan yuru, sonraki turda katilir
                ids[slot] = self.ctl.command(m, "goto", { pos = P0 })
              end
            else
              ids[slot] = self.ctl.command(m, "goto", { pos = tpos, via = { P0 }, path = seg })
            end
          else
            ids[slot] = self.ctl.command(m, "goto", { pos = tpos, path = seg })
          end
        end
      end
    end
    if next(ids) then
      local _, _, why = self:waitAll(ids, 180, st)
      if why == "interrupted" then return nil, "iptal" end
      if why == "timeout" and DEBUG_CONVOY then
        for sl, id in pairs(ids) do
          local mm = self:member(sl)
          if (mm.lastDone or 0) < id then
            self:log("DBG konvoy bekleme: " .. sl .. " pos " .. U.key(mm.pos) .. " durum " .. tostring(mm.state))
          end
        end
      end
    end
    if DEBUG_CONVOY then
      local parts = {}
      for i, sl in ipairs(train) do
        local mm = self:member(sl)
        parts[#parts + 1] = sl .. "=" .. tostring(idx[sl]) .. (ids[sl] and ((mm.lastOk == false) and ("!" .. tostring(mm.lastWhy)) or "+") or "")
      end
      self:log("DBG tur lead=" .. lead .. " " .. table.concat(parts, " "))
    end
    -- konumlari seritte bul
    local moved = false
    for _, slot in ipairs(train) do
      local m = self:member(slot)
      if m and m.pos then
        local j
        if U.eq(m.pos, P0) then j = 0 else
          for k = #path, 1, -1 do if U.eq(path[k], m.pos) then j = k; break end end
        end
        if j and j ~= idx[slot] then idx[slot] = j; moved = true end
      end
    end
    local done = true
    for i, slot in ipairs(train) do
      if U.online(self:member(slot)) and (idx[slot] or -1) < #path - (i - 1) then done = false end
    end
    if done then return true end
    if moved then stall = 0 else stall = stall + 1 end
    if stall >= 4 then return false, "konvoy ilerleyemiyor" end
    if self.state ~= st then return nil, "iptal" end
  end
end

function Unit:deploy()
  local st = "deploying"
  local leader = self:member("leader")
  local valid, verr = self:validate()
  if not valid then self:setState("idle", "Deploy yapilamaz: " .. verr); return end
  if not U.online(leader) or not leader.pos then
    self:setState("idle", "Deploy icin lider cevrimici olmali")
    return
  end
  if not self.origin then self.origin = U.copyPos(leader.pos) end
  if self.heading == nil then self.heading = leader.dir or 0 end
  -- karakoldan donuldukten sonra kaldigi yerden devam
  local rs = self.resumeS
  self.resumeS = nil
  self.s = (rs and rs > 0 and rs < self.cfg.length) and rs or 0
  self.d = 0
  self.ops, self.busy, self.queue, self.queued = {}, {}, {}, {}
  self:log("Deploy: baslangic " .. U.key(self.origin) .. " yon " .. U.dirName(self.heading)
    .. (self.s > 0 and (" (s=" .. self.s .. "'dan devam)") or ""))

  local function fail(why)
    if self.state == st then self:setState("paused", "Deploy basarisiz: " .. why) end
  end

  -- 0) Uzaksa (ornegin karakoldan) once konvoyla formasyonun arkasina gel
  if self.kind ~= "solo" and U.manhattan(leader.pos, self:slotPos("leader")) > 24 then
    local okc, whyc = self:convoy(self:worldPos(self.s - 9, self.d), st, { approach = self.heading })
    if okc == nil then return end
    if not okc then self:log("Konvoy tamamlanamadi: " .. tostring(whyc) .. "; tek tek yerlesiliyor") end
  end

  -- 1) Lider loader seridini (S2..M) kazip baslangica gecer (solo dogrudan baslangica)
  local id
  if self.kind ~= "solo" then
    id = self:issue("leader", "goto", { pos = self:slotPos("S2") })
    if not self:waitAll({ leader = id }, 900, st) or leader.lastOk == false then return fail("lider S2 noktasina gidemedi") end
  end
  id = self:issue("leader", "goto", { pos = self:slotPos("leader"), face = self.heading })
  if not self:waitAll({ leader = id }, 120, st) or leader.lastOk == false then return fail("lider baslangica gidemedi") end

  -- 2) Loaderlari yerlestir. Yol yoksa bir kol onlara tunel acar (eskort).
  for _, ls in ipairs(Unit.LOADERS) do
    local ok, why = self:placeLoader(ls, self:slotPos(ls), self.heading, st, function(esc) return self:slotPos(esc) end)
    if ok == nil then return fail(why) end
  end

  -- 3) Kollar yerlerine
  local ids = {}
  for _, s in ipairs(Unit.WINGS) do
    if U.online(self:member(s)) then
      ids[s] = self:issue(s, "goto", { pos = self:slotPos(s), face = self.heading, side = self:sideScan(s) })
    end
  end
  if not self:waitAll(ids, 900, st) then return fail("kollar yerlesemedi") end

  if self.autoStart then
    self.autoStart = false
    self:setState("mining", "Birim yerlesti, kazi basladi")
  else
    self:setState("ready", "Birim hazir. START ile kazi baslar.")
  end
end

---------------------------------------------------------------- cevher / damar
function Unit:onOre(p, name)
  if self.state ~= "mining" or not self.origin then return end
  local k = U.key(p)
  if self.queued[k] then return end
  self.queued[k] = true
  self.queue[#self.queue + 1] = { pos = p, name = name }
end

-- Suru zaten bu hucreyi kazacak mi? (rota uzerindeki kolonlar, ileride)
function Unit:inPath(p)
  local s2, d2, dy = self:toLocal(p)
  if dy ~= 0 then return false end
  for _, slot in ipairs(self.kind == "solo" and { "leader" } or Unit.MINERS) do
    local f, r = self:offset(slot)
    if d2 == r and s2 > self.s + f then return true end
  end
  return false
end

function Unit:nearOp(p)
  for _, op in pairs(self.ops) do
    if op.phase == "mining" and U.manhattan(op.ore, p) <= self.cfg.veinRadius then return true end
  end
  return false
end

function Unit:nearestFreeWing(p)
  local best, bd
  for _, s in ipairs(self.kind == "solo" and { "leader" } or Unit.WINGS) do
    local m = self:member(s)
    if U.online(m) and m.pos and not self.busy[s] and not m.full then
      local d = U.manhattan(m.pos, p)
      if not bd or d < bd then best, bd = s, d end
    end
  end
  return best, bd
end

function Unit:freeSpare()
  for _, s in ipairs(Unit.SPARES) do
    local m = self:member(s)
    if U.online(m) and m.pos and not self.busy[s] then return s end
  end
  return nil
end

function Unit:coverBox(pos)
  local cx, cz = U.chunk(pos)
  local R = self.cfg.loaderRadius or 0
  return { x1 = (cx - R) * 16, x2 = (cx + R) * 16 + 15, z1 = (cz - R) * 16, z2 = (cz + R) * 16 + 15 }
end

function Unit:startOp(wing, o)
  local R = self.cfg.veinRadius
  local bounds = {
    x1 = o.pos.x - R, x2 = o.pos.x + R, z1 = o.pos.z - R, z2 = o.pos.z + R,
    y1 = o.pos.y - R, y2 = o.pos.y + R,
  }
  local helper
  local M = self:member("M")
  if U.online(M) and M.pos then
    local cov = self:coverBox(M.pos)
    if inBox(o.pos, cov) then
      -- ana loader alaninda kal
      bounds.x1 = math.max(bounds.x1, cov.x1); bounds.x2 = math.min(bounds.x2, cov.x2)
      bounds.z1 = math.max(bounds.z1, cov.z1); bounds.z2 = math.min(bounds.z2, cov.z2)
    else
      helper = self:freeSpare()
      if not helper then
        self.stats.skipped = self.stats.skipped + 1
        self:log("Damar atlandi (bos loader yok) " .. U.key(o.pos))
        return false
      end
    end
  end
  local id = self:issue(wing, "vein", { ore = o.pos, bounds = bounds, max = self.cfg.veinMax })
  self.busy[wing] = true
  local op = { wing = wing, ore = o.pos, name = o.name, cmd = id, phase = "mining", helper = helper, hcmd = 0, started = U.now() }
  if helper then self.busy[helper] = true end
  self.ops[wing] = op
  self.stats.veins = self.stats.veins + 1
  self:log(wing .. " damara gitti: " .. U.short(o.name) .. " @" .. U.key(o.pos) .. (helper and (" (+" .. helper .. ")") or ""))
  return true
end

function Unit:dispatch()
  local i = 1
  while i <= #self.queue do
    local o = self.queue[i]
    local cur = Map.get(o.pos)
    local remove = false
    if not cur or not Blocks.isFocus(cur) then
      remove = true                       -- zaten kazilmis
    elseif self:inPath(o.pos) then
      remove = true                       -- suru zaten kazacak
    elseif not self:nearOp(o.pos) then
      local wing, dist = self:nearestFreeWing(o.pos)
      if wing then
        remove = true
        if dist > self.cfg.veinReach then
          self.stats.skipped = self.stats.skipped + 1
        else
          self:startOp(wing, o)
        end
      end
    end
    if remove then table.remove(self.queue, i) else i = i + 1 end
  end
end

function Unit:endOp(op, why)
  self.ops[op.wing] = nil
  self.busy[op.wing] = nil
  if op.helper then self.busy[op.helper] = nil end
  if why then self:log(op.wing .. " damar islemi bitti: " .. why) end
end

function Unit:sendBack(op)
  local m = self:member(op.wing)
  op.phase = "return"
  op.cmd = self.ctl.command(m, "goto", { pos = self:slotPos(op.wing), face = self.heading, side = self:sideScan(op.wing) })
  if op.helper then
    local h = self:member(op.helper)
    if h and h.pos then
      local target = self:slotPos(op.helper)
      op.hcmd = self.ctl.command(h, "goto", { pos = target, path = self:path(h, target), face = self.heading })
    end
  end
end

function Unit:updateOps()
  for _, op in pairs(self.ops) do
    local m = self:member(op.wing)
    if not m then
      self:endOp(op, "uye yok")
    elseif not U.online(m) then
      if U.now() - (m.lastSeen or 0) > self.cfg.offlineGrace * 2 then self:endOp(op, "cevrimdisi") end
    elseif op.phase == "mining" then
      if (m.lastDone or 0) >= op.cmd then
        self:sendBack(op)
      elseif U.now() - op.started > self.cfg.veinTimeout then
        self:log(op.wing .. " damar zaman asimi, geri cagriliyor")
        self:sendBack(op)
      end
    elseif op.phase == "return" and (m.lastDone or 0) >= op.cmd then
      local h = op.helper and self:member(op.helper)
      if not h or (h.lastDone or 0) >= op.hcmd or not U.online(h) then
        self:endOp(op)
      end
    end
  end
end

-- Yardimci loaderlar damar kazan kolu takip eder (kazilmis tuneller uzerinden)
function Unit:followHelpers()
  for _, op in pairs(self.ops) do
    if op.helper and op.phase == "mining" then
      local h, w = self:member(op.helper), self:member(op.wing)
      if U.online(h) and w and h.pos and w.pos and (h.lastDone or 0) >= op.hcmd then
        if U.manhattan(h.pos, w.pos) > self.cfg.helperDist then
          local path = self:path(h, w.pos)
          while #path > 0 and U.manhattan(path[#path], w.pos) < 2 do path[#path] = nil end
          if #path > 0 then
            op.hcmd = self.ctl.command(h, "goto", { pos = path[#path], path = path })
          end
        end
      end
    end
  end
end

---------------------------------------------------------------- yakit
local FEED_CHAIN = { "leader", "M", "S1", "S2" }

function Unit:feederFor(i)
  for j = i - 1, 1, -1 do
    local g = self:member(FEED_CHAIN[j])
    if U.online(g) and (g.fuelItems or 0) > 0 and not self.busy[FEED_CHAIN[j]] then return j end
  end
  return nil
end

function Unit:feedLoaders()
  if U.now() - self.lastFeed < 20 then return false end
  for i = #FEED_CHAIN, 2, -1 do
    local slot = FEED_CHAIN[i]
    local t = self:member(slot)
    if U.online(t) and not self.busy[slot] and (t.fuel or 0) < self.cfg.loaderFuelMin then
      local j = self:feederFor(i)
      if j then
        local giver, taker = FEED_CHAIN[j], FEED_CHAIN[j + 1]
        local gm, tm = self:member(giver), self:member(taker)
        if tm and U.eq(gm.pos, self:slotPos(giver)) and U.eq(tm.pos, self:slotPos(taker)) then
          self.lastFeed = U.now()
          self:log(giver .. " -> " .. taker .. " yakit aktariyor")
          local id = self:issue(giver, "feed", { count = self.cfg.feedCount })
          self:waitAll({ [giver] = id }, 30)
          return true
        end
      end
    end
  end
  return false
end

function Unit:recallReason()
  local home = math.abs(self.s) + math.abs(self.d) + 4
  for i, slot in ipairs(self:slotList()) do
    local m = self:member(slot)
    if U.online(m) then
      if m.full then return slot .. " envanteri dolu" end
      local extra = m.pos and U.manhattan(m.pos, self:slotPos(slot)) or 0
      if (m.fuel or 0) < home + extra + self.cfg.fuelMargin then
        local canFeed = false
        if IS_LOADER[slot] then
          for ci, cs in ipairs(FEED_CHAIN) do
            if cs == slot then canFeed = self:feederFor(ci) ~= nil end
          end
        elseif (m.fuelItems or 0) > 0 then
          canFeed = true
        end
        if not canFeed then return slot .. " yakiti az (" .. tostring(m.fuel) .. ")" end
      end
    end
  end
  return nil
end

---------------------------------------------------------------- kazi
function Unit:detourTarget()
  if self.kind == "solo" then return self.d end
  local sum, n = 0, 0
  for _, op in pairs(self.ops) do
    if op.phase == "mining" then
      local _, d2 = self:toLocal(op.ore)
      sum = sum + d2; n = n + 1
    end
  end
  if n == 0 then return self.d end
  local m = self.cfg.detourMax or 0
  return U.clamp(math.floor(sum / n + 0.5), -m, m)
end

-- Yanal kayma, damar kazan bir kolun ustune binecekse bekle
function Unit:clashesWithBusy(ns, nd)
  for slot in pairs(self.busy) do
    local b = self:member(slot)
    if b and b.pos then
      for _, s in ipairs(Unit.SLOTS) do
        if self:member(s) and not self.busy[s] then
          if U.manhattan(self:slotPos(s, ns, nd), b.pos) <= 1 then return true end
        end
      end
    end
  end
  return false
end

function Unit:checkOffline()
  for _, slot in ipairs(self:slotList()) do
    local m = self:member(slot)
    if m and not self.busy[slot] and not U.online(m) then
      self.offlineSince = self.offlineSince or U.now()
      if U.now() - self.offlineSince > self.cfg.offlineGrace then
        self.offlineSince = nil
        self:setState("paused", slot .. " cevrimdisi, birim durduruldu")
      end
      return true
    end
  end
  self.offlineSince = nil
  return false
end

function Unit:formationStep(ns, nd, st)
  for attempt = 1, 3 do
    local ids = {}
    for _, slot in ipairs(self:slotList()) do
      local m = self:member(slot)
      if m and not self.busy[slot] and U.online(m) then
        local target = self:slotPos(slot, ns, nd)
        if IS_LOADER[slot] then
          if not U.eq(m.pos, target) then
            ids[slot] = self.ctl.command(m, "goto", { pos = target, path = self:path(m, target), face = self.heading })
          end
        else
          ids[slot] = self.ctl.command(m, "goto", { pos = target, face = self.heading, side = self:sideScan(slot) })
        end
      end
    end
    local ok, failed, why = self:waitAll(ids, self.cfg.stepTimeout, st)
    if why == "interrupted" then return false end
    local minerFail = {}
    for _, s in ipairs(failed or {}) do
      if not IS_LOADER[s] then minerFail[#minerFail + 1] = s
      else self:log(s .. " slotuna ulasamadi: " .. tostring(self:member(s).lastWhy)) end
    end
    if ok and #minerFail == 0 then
      self.s, self.d = ns, nd
      self.stats.steps = self.stats.steps + 1
      return true
    end
    self:log("Adim tekrarlaniyor (" .. attempt .. "): " .. (why or table.concat(minerFail, ",")))
  end
  self:setState("paused", "Formasyon adimi basarisiz, birim durduruldu")
  return false
end

function Unit:mineTick()
  local st = "mining"
  local reason = self:recallReason()
  if reason then
    self.autoResume = (self.outpost ~= nil)
    self:setState("recalling", (self.outpost and "Karakola donus (hizmet sonrasi devam): " or "Eve donus: ") .. reason)
    return
  end
  if self:checkOffline() then os.sleep(1); return end

  self:updateOps()
  self:dispatch()
  self:followHelpers()

  if next(self.ops) == nil and self:feedLoaders() then return end

  local ns, nd = self.s, self.d
  if next(self.ops) then
    -- damar var: lider o yone dogru ilerler (yanal sapma)
    local td = self:detourTarget()
    if td == self.d then os.sleep(0.3); return end
    nd = self.d + U.sign(td - self.d)
    if self:clashesWithBusy(ns, nd) then os.sleep(0.3); return end
  elseif self.d ~= 0 then
    -- damar bitti: eski rotaya geri don
    nd = self.d - U.sign(self.d)
  else
    if self.s >= self.cfg.length then
      self.autoResume = false
      self:setState("recalling", "Rota tamamlandi, eve donuluyor")
      return
    end
    -- suru icindeyse diger katmanlardan fazla one gecme
    local sw = self.parent and self.ctl.swarms[self.parent]
    if sw and not sw:canAdvance(self) then os.sleep(0.3); return end
    ns = self.s + 1
  end
  self:formationStep(ns, nd, st)
end

---------------------------------------------------------------- eve donus
function Unit:recall()
  local st = "recalling"
  if self.s > 0 then self.resumeS = self.s end
  self.ops, self.busy, self.queue = {}, {}, {}
  -- karakol bagliysa dogrudan karakola git (miner'lar kazar, loaderlar onlarin tunellerini izler)
  local op = self.outpost and self.ctl.outposts[self.outpost]
  if op then
    self.s, self.d = 0, 0
    return self:returnToOutpost(op, st)
  end
  local ids = {}
  for _, slot in ipairs(Unit.SLOTS) do
    local m = self:member(slot)
    if U.online(m) and m.pos then
      local target = self:slotPos(slot, 0, 0)
      if IS_LOADER[slot] then
        ids[slot] = self.ctl.command(m, "goto", { pos = target, path = self:path(m, target, 30000), face = self.heading })
      else
        ids[slot] = self.ctl.command(m, "goto", { pos = target, face = self.heading })
      end
    end
  end
  local ok, _, why = self:waitAll(ids, 120 + 3 * (math.abs(self.s) + math.abs(self.d) + 10), st)
  if why == "interrupted" then return end
  -- yerine varamayan loaderlari yeni yolla tekrar dene
  for _, ls in ipairs(Unit.LOADERS) do
    local m = self:member(ls)
    local target = self:slotPos(ls, 0, 0)
    if U.online(m) and m.pos and not U.eq(m.pos, target) then
      if self:moveLoader(ls, target, self.heading, st, 300, 4) == nil then return end
    end
  end
  self.s, self.d = 0, 0
  ids = {}
  for _, slot in ipairs(Unit.SLOTS) do
    local m = self:member(slot)
    if U.online(m) then
      ids[slot] = self.ctl.command(m, "park", { pos = self:slotPos(slot, 0, 0), face = self.heading })
    end
  end
  self:waitAll(ids, 120, st)
  if self.state == st then
    self:setState("parked", "Birim eve dondu" .. (ok and "" or " (bazi uyeler ulasamadi)"))
  end
end

---------------------------------------------------------------- karakol
-- Karakolda bu birime ayrilan park sirasi (her birime Outpost.PER_UNIT yer)
function Unit:outpostBase(o)
  return self.ctl.outpostBase(o, self.name)
end

-- Karakolun dock'unu kilitle (ayni anda tek turtle hizmet alir)
function Unit:lockDock(o, st)
  while o.lockedBy and o.lockedBy ~= self.name and U.now() - (o.lockedAt or 0) < 600 do
    if self.state ~= st then return false end
    os.sleep(0.5)
  end
  o.lockedBy, o.lockedAt = self.name, U.now()
  return true
end

-- Karakola giden miner icin ara noktalar: kendi katina dik in, katinda yatay git,
-- hedef sutunun altina gel. (kat = dock'un 2+k blok alti; her turtle'in kati farkli)
function Unit:cruiseVia(m, target, k)
  local cy = target.y - 2 - k
  return {
    { x = m.pos.x, y = cy, z = m.pos.z },
    { x = target.x, y = cy, z = target.z },
  }
end

function Unit:returnToOutpost(o, st)
  self:log("Karakola donuluyor: " .. o.name .. " @" .. U.key(o.pos))
  local base = self:outpostBase(o)
  local order, idx = {}, {}
  for _, slot in ipairs(self:slotList()) do
    local m = self:member(slot)
    if U.online(m) and m.pos then order[#order + 1] = slot; idx[slot] = base + #order end
  end
  local maxK = base + #order
  for _, p in ipairs(Outpost.points(o)) do
    local j = Outpost.laneIndex(o, p.pos)
    if j and j > maxK then maxK = j end
  end
  -- uzaktaysak once konvoyla karakolun yakinina gel (loaderlar miner'larla birlikte)
  do
    local L = self:member("leader")
    local near = Outpost.lane(o, maxK + 2)
    near.y = near.y - 3
    if self.kind ~= "solo" and U.online(L) and L.pos and U.manhattan(L.pos, near) > 24 then
      -- once kendi katinda serit ekseni boyunca (gruplar farkli sutunlara), sonra kendi sutunundan
      -- yukari, en son yatay: ust uste katmanlardaki gruplarin yollari kesismez
      local a = (o.dir == 1 or o.dir == 3) and "x" or "z"
      local b = (a == "x") and "z" or "x"
      local okc, whyc = self:convoy(near, st, { order = a .. "y" .. b })
      if okc == nil then return end
      if not okc then self:log("Konvoy tamamlanamadi: " .. tostring(whyc) .. "; tek tek devam") end
    end
  end
  local leader = self:member("leader")
  local function fail(why)
    if o.lockedBy == self.name then o.lockedBy = nil end
    if self.state == st then self:setState("paused", "Karakola donus basarisiz: " .. why) end
  end

  -- 1) Lider seridi (en uzaktan dock'a) ve loaderlarin park yerlerini kazar
  if U.online(leader) then
    local id = self:issue("leader", "goto", { pos = Outpost.lane(o, maxK), via = self:cruiseVia(leader, Outpost.lane(o, maxK), idx.leader) })
    if not self:waitAll({ leader = id }, 1800, st) then return fail("lider karakola varamadi") end
    -- serit ve dock'u kullanirken kilitle (baska turtle hizmet almasin)
    if not self:lockDock(o, st) then return end
    id = self:issue("leader", "goto", { pos = Outpost.lane(o, 0) })
    if not self:waitAll({ leader = id }, 300, st) then return fail("lider seridi kazamadi") end
    for _, ls in ipairs(Unit.LOADERS) do
      if idx[ls] then
        id = self:issue("leader", "goto", { pos = Outpost.park(o, idx[ls]), path = Outpost.pathFromDock(o, idx[ls]) })
        if not self:waitAll({ leader = id }, 300, st) then return fail("loader park yeri kazilamadi") end
        id = self:issue("leader", "goto", { pos = Outpost.lane(o, 0), path = Outpost.pathToDock(o, idx[ls]) })
        if not self:waitAll({ leader = id }, 300, st) then return fail("lider dock'a donemedi") end
      end
    end
    id = self:issue("leader", "goto", { pos = Outpost.park(o, idx.leader), path = Outpost.pathFromDock(o, idx.leader), face = o.dir })
    if not self:waitAll({ leader = id }, 300, st) then return fail("lider park edemedi") end
    o.lockedBy = nil
  end

  -- 2) Diger miner'lar park yerlerine (kazarak)
  local ids = {}
  for _, slot in ipairs(order) do
    if slot ~= "leader" and not IS_LOADER[slot] then
      local m = self:member(slot)
      ids[slot] = self:issue(slot, "goto", { pos = Outpost.park(o, idx[slot]), face = o.dir,
        via = self:cruiseVia(m, Outpost.park(o, idx[slot]), idx[slot]) })
    end
  end
  if not self:waitAll(ids, 1800, st) and self.state ~= st then return end
  -- varamayanlari tek tek tekrar gonder
  for _, slot in ipairs(order) do
    if slot ~= "leader" and not IS_LOADER[slot] then
      local m = self:member(slot)
      for _ = 1, 3 do
        if not (U.online(m) and m.pos) or U.eq(m.pos, Outpost.park(o, idx[slot])) then break end
        local id = self:issue(slot, "goto", { pos = Outpost.park(o, idx[slot]), face = o.dir })
        if not self:waitAll({ [slot] = id }, 300, st) and self.state ~= st then return end
      end
    end
  end

  -- 3) Loaderlar (bilinen hava uzerinden, gerekirse eskortla); serit kullanilabilecegi icin kilitli
  local anyLoader = false
  for _, ls in ipairs(Unit.LOADERS) do if idx[ls] then anyLoader = true end end
  if anyLoader and not self:lockDock(o, st) then return end
  for _, ls in ipairs(Unit.LOADERS) do
    if idx[ls] then
      local ok, why = self:placeLoader(ls, Outpost.park(o, idx[ls]), o.dir, st, function(esc) return Outpost.park(o, idx[esc]) end, true)
      if ok == nil then return fail(why) end
    end
  end
  if o.lockedBy == self.name then o.lockedBy = nil end

  -- 4) Hizmet: her turtle kendi basina park -> bosaltma noktasi -> yakit noktasi -> park.
  --    Noktalar ayri ayri kilitlenir (farkli noktalarda ayni anda hizmet), serit sadece
  --    yururken kilitlenir. Sunucusuz karakolda tek nokta dock'tur (bosalt + yakit birlikte).
  local points = {}
  for _, p in ipairs(Outpost.points(o)) do
    local j = (U.eq(p.pos, o.pos)) and 0 or Outpost.laneIndex(o, p.pos)
    if j then points[#points + 1] = { p = p, j = j } else self:log("Gecersiz nokta atlandi: " .. U.key(p.pos)) end
  end
  o.pointBusy = o.pointBusy or {}

  local function acquireLane(owner)
    while o.lockedBy and o.lockedBy ~= owner and U.now() - (o.lockedAt or 0) < 600 do
      if self.state ~= st then return false end
      os.sleep(0.3)
    end
    o.lockedBy, o.lockedAt = owner, U.now()
    return true
  end
  local function releaseLane(owner) if o.lockedBy == owner then o.lockedBy = nil end end

  local function acquirePoint(kind, owner)
    local any = false
    for _, pt in ipairs(points) do if pt.p.type == kind or pt.p.type == "both" then any = true end end
    if not any then return nil end
    while true do
      if self.state ~= st then return nil end
      local best
      for _, pt in ipairs(points) do
        local p = pt.p
        if (p.type == kind or p.type == "both") and not o.pointBusy[p.id] then
          -- yakit noktasinda stok bilgisi varsa dolu olani tercih et
          if not best or (kind == "fuel" and (best.p.stock or 1) <= 0 and (p.stock or 1) > 0) then best = pt end
        end
      end
      if best then
        o.pointBusy[best.p.id] = owner
        if kind == "fuel" and best.p.stock and best.p.stock <= 0 then
          self:log("UYARI: " .. o.name .. " yakit noktasi #" .. best.p.id .. " bos gorunuyor")
        end
        return best
      end
      os.sleep(0.3)
    end
  end

  local function serviceOne(slot)
    local m = self:member(slot)
    local k = idx[slot]
    if not (U.online(m) and U.eq(m.pos, Outpost.park(o, k))) then
      self:log(slot .. " park yerinde degil, hizmet atlandi")
      return
    end
    local owner = self.name .. ":" .. slot
    local loader = IS_LOADER[slot]
    local cur = { pos = Outpost.park(o, k), j = k }
    local held
    local function travel(dest)
      if not acquireLane(owner) then return false end
      local id = self.ctl.command(m, "goto", { pos = dest.pos, path = Outpost.route(o, cur, dest) })
      self:waitAll({ [slot] = id }, 300, st)
      releaseLane(owner)
      if U.eq(m.pos, dest.pos) then cur = dest; return true end
      self:log(slot .. " karakolda hedefe ulasamadi: " .. tostring(m.lastWhy))
      return false
    end
    local function visit(kind)
      local pt = acquirePoint(kind, owner)
      if not pt then return false end
      if not travel({ pos = pt.p.pos, j = pt.j }) then o.pointBusy[pt.p.id] = nil; return false end
      if held then o.pointBusy[held.p.id] = nil end
      held = pt
      local both = pt.p.type == "both"
      local id = self.ctl.command(m, "service", {
        deposit = (kind == "deposit") or both,
        fuel = (kind == "fuel") or both,
        depositSide = pt.p.depositSide or pt.p.side or "down",
        fuelSide = pt.p.fuelSide or pt.p.side or "up",
        fuelTarget = loader and cfg.outpostLoaderFuel or cfg.outpostMinerFuel,
        keepFuel = loader and cfg.outpostLoaderKeep or cfg.outpostMinerKeep,
      })
      self:waitAll({ [slot] = id }, 120, st)
      return both
    end
    local both = visit("deposit")
    if not both and self.state == st then visit("fuel") end
    if self.state == st then travel({ pos = Outpost.park(o, k), j = k }) end
    if held then o.pointBusy[held.p.id] = nil end
    local want = loader and cfg.outpostLoaderFuel or cfg.outpostMinerFuel
    if (m.fuel or 0) < want * 0.9 then
      self:log("UYARI: " .. slot .. " yeterli yakit alamadi (" .. tostring(m.fuel) .. "), yakit sandigi bos olabilir")
    else
      self:log(slot .. " karakolda hizmet aldi (yakit " .. tostring(m.fuel) .. ")")
    end
  end

  local tasks = {}
  for _, slot in ipairs(order) do tasks[#tasks + 1] = function() serviceOne(slot) end end
  if #tasks > 0 then parallel.waitForAll(table.unpack(tasks)) end

  if self.state ~= st then return end
  -- karakolda bekleyen yeni turtle'lari bos miner slotlarina al
  if self.ctl.fillFromReserve then self.ctl.fillFromReserve(self, o) end
  if self.autoResume and not self.parent then
    self.autoResume = false
    self.autoStart = true
    self:setState("deploying", "Karakolda hizmet bitti, kaldigi yerden devam ediyor")
  else
    self:setState("parked", "Karakolda park etti: " .. o.name)
  end
end

return Unit
