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
local AStar = require("lib.astar")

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
  self.stateAt = U.now()
  if data then
    self.auto = data.auto            -- otomatik kazi kaydi (bant, yon...)
    self.trip = data.trip            -- suren seferin baslangic anlik kopyasi (skor tablosu)
    self.returnWhy = data.returnWhy
    self.routeDone = data.routeDone      -- rota sonuna kadar kazildi (otomatik kazi siradaki rotaya gecer)
    self.chainNext = data.chainNext      -- rota bitince karakola donme, rota sonunda bekle (oto: siradaki serit)
    self.laneLen = data.laneLen          -- otomatik kazinin serit uzunlugu (cfg.length = karakoldan max uzaklik)
    U.merge(self.cfg, data.cfg)
    self.cfg.area = nil   -- eski deneme surumunun ayari (artik length kullanilir)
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
    kind = self.kind, parent = self.parent, outpost = self.outpost, resumeS = self.resumeS,
    cfg = self.cfg, slots = self.slots, origin = self.origin, heading = self.heading,
    s = self.s, d = self.d, state = self.state, stats = self.stats,
    auto = self.auto, trip = self.trip, returnWhy = self.returnWhy, routeDone = self.routeDone,
    chainNext = self.chainNext, laneLen = self.laneLen,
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
-- Rotanin uzunlugu: otomatik kazida seridin uzunlugu, elle kazida cfg.length
function Unit:routeLen()
  return self.laneLen or self.cfg.length
end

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

-- Yan tarama: spread=1 iken kollar bitisik, sadece en distakiler disari bakar. spread>1 iken her kol
-- iki yanina bakar; spread>=3 iken liderin yanlari kollarin taramasina girmez, lider de bakar.
-- (spread<=3 tum koridoru tarar; daha genis aralikta kollarin arasinda taranmayan seritler kalir.)
-- spread=1 iken her miner, yaninda baska miner olmayan tarafa bakar: tam grupta sadece L3 sola,
-- R3 saga bakar; eksik kanatli grupta (ornegin R kollari yok) en distaki kol / lider o tarafi tarar,
-- boylece gorulen koridor (otomatik kazinin serit genisligi) kanat sayisina gore en genis olur.
function Unit:sideScan(slot)
  if self.kind == "solo" then return "both" end
  if IS_LOADER[slot] then return nil end
  local sp = self.cfg.spread or 1
  if sp > 1 and slot ~= "leader" then return "both" end
  if sp >= 3 and slot == "leader" then return "both" end
  if sp > 1 then return nil end
  local side, i = slot:sub(1, 1), tonumber(slot:sub(2)) or 0
  local function has(s, k) return k == 0 and self.slots.leader ~= nil or (k >= 1 and k <= 3 and self.slots[s .. k] ~= nil) end
  local left, right
  if slot == "leader" then
    left, right = not has("L", 1), not has("R", 1)
  else
    local inner, outer = has(side, i - 1), has(side, i + 1)
    if side == "L" then left, right = not outer, not inner else left, right = not inner, not outer end
  end
  if left and right then return "both" end
  return left and "left" or (right and "right" or nil)
end

---------------------------------------------------------------- yardimcilar
function Unit:member(slot)
  local id = self.slots[slot]
  return id and self.ctl.members[id] or nil
end

function Unit:log(msg) self.ctl.log("[" .. self.name .. "] " .. msg) end

function Unit:setState(st, msg)
  if st ~= self.state then self.stateAt = U.now() end
  self.state = st
  if msg then self.msg = msg; self:log(msg) end
  -- karakoldan/baslangictan cikis: yeni sefer (suru icindeki gruplarin seferini suru tutar)
  if (st == "deploying" or st == "mining") and not self.trip and not self.parent and self.ctl.tripBegin then
    self.ctl.tripBegin(self)
  end
  self.ctl.dirty = true
end

-- Sefer bitti (karakola/eve donuldu): skor tablosu
function Unit:finishTrip()
  if not self.parent and self.ctl.tripEnd then self.ctl.tripEnd(self, self.returnWhy or "Eve donuldu") end
  self.returnWhy = nil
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

-- Cevrimici tum uyeler formasyondaki yerlerinde (en fazla 1 blok sapma) mi?
function Unit:inFormation()
  if not self.origin then return false end
  for _, slot in ipairs(self:slotList()) do
    local m = self:member(slot)
    if U.online(m) and m.pos and U.manhattan(m.pos, self:slotPos(slot)) > 1 then return false end
  end
  return true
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

-- Eski (tur tabanli) konvoy: follow komutunu bilmeyen (ver<2) turtle varsa kullanilir.
local function legacyConvoy(self, train, path, P0, dest, st)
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

-- Konvoy takilirsa turtle'lari ASLA tek tek uzaga gondermeyiz (lider loaderin chunk'indan
-- cikip donar). Bulunduklari yerden yeniden konvoy kurulur. Lider hedefe yakinsa (near)
-- tek tek devam guvenlidir. Donus: true | false (yakin, tek tek devam edilebilir) | nil (iptal/vazgecildi)
function Unit:convoySafe(dest, st, opts, near)
  near = near or 24
  for attempt = 1, 10 do
    local ok, why = self:convoy(dest, st, opts)
    if ok or ok == nil then return ok end
    local L = self:member("leader")
    if L and L.pos and U.manhattan(L.pos, dest) <= near then
      self:log("Konvoy tamamlanamadi (" .. tostring(why) .. ") ama hedef yakin; tek tek devam")
      return false
    end
    self:log(("Konvoy takildi (%s); grup bir arada, yeniden kuruluyor (%d/10)"):format(tostring(why), attempt))
    if self.state ~= st then return nil end
    os.sleep(3)
    if self.state ~= st then return nil end
  end
  self:setState("paused", "Konvoy 10 kez takildi; turtle'lar bir arada bekliyor (elle kontrol edin)")
  return nil
end

-- opts.order: eksen sirasi; opts.approach: hedefe bu yonde (U.DIRS) duz bir son bolumle yaklas
-- opts.back: duz son bolumun uzunlugu (varsayilan 14)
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
    local back = opts.back or 14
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
  -- Yol formasyonun icinden geciyorsa (ornegin geri donuste once M/S1/S2'nin ustunden) lider
  -- onlara takilir, onlar da lideri bekler: kilitlenme. Yolun turtle'lara yakin ilk kismini
  -- turtle'larin etrafindan dolasan bir A* yoluyla degistir.
  do
    local others = {}
    for _, m in pairs(self.ctl.members) do
      if m ~= leader and m.pos and U.online(m) then others[#others + 1] = m.pos end
    end
    local k = 0
    for i = 1, math.min(#path, 16) do
      for _, p in ipairs(others) do
        if U.manhattan(p, path[i]) <= 1 then k = i; break end
      end
    end
    if k > 0 and k < #path then
      local wp = path[k + 1]
      local pre, reached = self:digPath(leader, wp)
      if reached then
        local np = {}
        for _, c in ipairs(pre) do np[#np + 1] = c end
        for i = k + 2, #path do np[#np + 1] = path[i] end
        -- birlestirme dongu yaratmis olabilir: tekrar temizle
        local clean, at = {}, { [U.key(P0)] = 0 }
        for _, c in ipairs(np) do
          local ck = U.key(c)
          if at[ck] then
            for j = #clean, at[ck] + 1, -1 do at[U.key(clean[j])] = nil; clean[j] = nil end
          else
            clean[#clean + 1] = c
            at[ck] = #clean
          end
        end
        path = clean
      end
    end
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
  -- eski ajan calistiran turtle varsa (uzaktan guncellenmemis) eski usule don
  for _, slot in ipairs(train) do
    if (self:member(slot).ver or 1) < 2 then
      self:log(slot .. " eski ajan (guncelleyin: 'update'); eski konvoy kullaniliyor")
      return legacyConvoy(self, train, path, P0, dest, st)
    end
  end
  -- Surekli konvoy: her turtle tum yolu bir kerede alir ("follow") ve kontrolcunun
  -- gonderdigi "limit" indeksine kadar durmadan yurur. Arkadaki, ondekinin GAP blok
  -- gerisine kadar gelebilir; ondeki, arkadakinden GAP+SLACK bloktan fazla acilamaz.
  -- Boylece biri durursa hem arkasi hem onu bekler (kimse loaderlarin chunk'indan kopmaz).
  local GAP = (cfg.convoyGap or 2) + 1        -- yol indeksi farki (bos blok + 1)
  local SLACK = cfg.convoySlack or 2
  local endI, ids = {}, {}
  for i, slot in ipairs(train) do endI[slot] = #path - (i - 1) end
  self:log(("Konvoy: %d turtle, %d blok -> %s (aralik %d)"):format(#train, #path, U.key(dest), GAP - 1))

  local function idxOf(slot)
    local m = self:member(slot)
    if m and ids[slot] and m.progId == ids[slot] then return m.progI or -1 end
    return -1
  end
  local function active()
    local r = {}
    for _, slot in ipairs(train) do
      if ids[slot] and U.online(self:member(slot)) then r[#r + 1] = slot end
    end
    return r
  end
  local function stopAll()
    for slot, id in pairs(ids) do
      local m = self:member(slot)
      if m and (m.lastDone or 0) < id then self.ctl.command(m, "stop") end
    end
  end

  for _, slot in ipairs(train) do
    local m = self:member(slot)
    if endI[slot] >= 0 and U.online(m) and m.pos then
      local params = { start = P0, path = path, last = endI[slot], limit = -1 }
      if not U.eq(m.pos, P0) then
        -- yola katilis: diger turtle'larin icinden degil etrafindan (miner gerekirse kazar)
        local pre, reached
        if IS_LOADER[slot] then pre, reached = self:path(m, P0, 8000, true)
        else pre, reached = self:digPath(m, P0, nil, 4000, true) end
        if reached then params.pre = pre end
      end
      ids[slot] = self.ctl.command(m, "follow", params)
    end
  end

  -- Yuklu alan korumasi: tren uzayinca (turtle basina GAP..GAP+SLACK blok) kuyruktaki kollar
  -- liderin hemen arkasindaki loaderlardan 2 chunk'tan fazla geride kalip donuyordu (bir oyuncu
  -- gelip chunk'i yukleyene kadar butun ekip bekliyordu). Bir loader, su an loaderlarin yukledigi
  -- alanda olan bir miner'i ya da arkadakilerin yurumesi gereken yolu yuksuz birakacaksa ilerlemez;
  -- bu sirada arkadakiler sikisarak (1 blok arayla) yetisir.
  local R = self.cfg.loaderRadius or 1
  local function cdist(a, b)
    local ax, az = U.chunk(a)
    local bx, bz = U.chunk(b)
    return math.max(math.abs(ax - bx), math.abs(az - bz))
  end
  -- loaderin [i0, i1] yol araliginda (i0 = -1: henuz yola katilmamis, kendi yerinde) gececegi hucreler
  local function cellsOf(slot, i0, i1)
    local r = {}
    if i0 < 0 then
      local m = self:member(slot)
      if m and m.pos then r[1] = m.pos end
      i0 = 0
    end
    for j = i0, i1 do r[#r + 1] = (j == 0) and P0 or path[j] end
    return r
  end
  local function coversAll(cells, q)
    for _, c in ipairs(cells) do if cdist(c, q) > R then return false end end
    return #cells > 0
  end
  local squeeze = false

  local sent, sentAt = {}, {}
  local lastSum, lastMove = nil, U.now()
  while true do
    if self.state ~= st then stopAll(); return nil, "iptal" end
    local act = active()
    if #act == 0 then return false, "konvoyda cevrimici turtle yok" end
    local all, sum = true, ""
    for _, slot in ipairs(act) do
      local m = self:member(slot)
      if (m.lastDone or 0) >= ids[slot] then
        if m.lastDone == ids[slot] and m.lastOk == false then
          stopAll()
          return false, slot .. ": " .. tostring(m.lastWhy)
        end
      else
        all = false
      end
      -- ilerleme: yol indeksi ya da (yola katilmak icin yuruyenler) konum
      sum = sum .. idxOf(slot) .. (m.pos and U.key(m.pos) or "") .. ";"
    end
    if all then return true end
    if sum ~= lastSum then lastSum, lastMove = sum, U.now()
    elseif U.now() - lastMove > 90 then stopAll(); return false, "konvoy ilerleyemiyor" end

    -- korunacak noktalar: loaderlarin su an yukledigi alandaki miner'lar ve arkadakilerin
    -- henuz yuruyecegi yol hucreleri (en geridekinden en geri loadera kadar)
    local loaders, minerLo, loaderLo = {}, nil, nil
    for _, slot in ipairs(act) do
      local i = idxOf(slot)
      if IS_LOADER[slot] then
        loaders[#loaders + 1] = slot
        loaderLo = math.min(loaderLo or i, i)
      else
        minerLo = math.min(minerLo or i, i)
      end
    end
    local guard = {}
    if #loaders > 0 then
      local pts = {}
      for _, m in pairs(self.ctl.members) do
        if m.unit == self.name and not IS_LOADER[m.slot] and U.online(m) and m.pos then pts[#pts + 1] = m.pos end
      end
      if minerLo and loaderLo and minerLo < loaderLo then
        for j = math.max(minerLo, 0), math.max(loaderLo, 0) do pts[#pts + 1] = (j == 0) and P0 or path[j] end
      end
      for _, q in ipairs(pts) do
        for _, ls in ipairs(loaders) do
          local lm = self:member(ls)
          if lm.pos and cdist(lm.pos, q) <= R then guard[#guard + 1] = q; break end
        end
      end
    end
    -- loaderlarin bu turda izin verilen yol araliklari (henuz karar verilmeyenler: son gonderilen)
    local lim = {}
    for _, ls in ipairs(loaders) do lim[ls] = math.max(idxOf(ls), sent[ls] or idxOf(ls)) end
    local capped = false

    -- en ondeki yerine vardiysa (ya da bir loader yuklu alan icin bekliyorsa) arkadakiler sikisarak dizilir
    local headDone = idxOf(act[1]) >= endI[act[1]]
    local back = (headDone or squeeze) and 1 or GAP
    for k, slot in ipairs(act) do
      local l = endI[slot]
      if k > 1 then l = math.min(l, idxOf(act[k - 1]) - back) end
      if k < #act then l = math.min(l, idxOf(act[k + 1]) + GAP + SLACK) end
      if IS_LOADER[slot] and #guard > 0 then
        local cur = idxOf(slot)
        local ok = cur
        for j = math.max(cur, 0) + ((cur < 0) and 0 or 1), l do
          local here = (j == 0) and P0 or path[j]
          local fine = true
          for _, q in ipairs(guard) do
            if cdist(here, q) > R then
              local other = false
              for _, ls in ipairs(loaders) do
                if ls ~= slot and coversAll(cellsOf(ls, idxOf(ls), lim[ls]), q) then other = true; break end
              end
              if not other then fine = false; break end
            end
          end
          if not fine then break end
          ok = j
        end
        if ok < l then l, capped = ok, true end
        lim[slot] = math.max(cur, l)
      end
      if sent[slot] ~= l or U.now() - (sentAt[slot] or 0) > 3 then
        sent[slot], sentAt[slot] = l, U.now()
        self.ctl.send(self:member(slot).id, { t = "limit", id = ids[slot], n = l })
      end
    end
    if capped and not squeeze then self:log("Konvoy: loader arkadakileri yuklu alanda tutmak icin bekliyor") end
    squeeze = capped
    os.sleep(0.2)
  end
end

---------------------------------------------------------------- paralel yerlesim
-- Turtle'lari ayni anda yerlerine gotur. Her turda bekleyen her turtle icin A* ile yol
-- aranir: diger turtle'larin durdugu hucrelerden ve hareket halindekilerin rezerve ettigi
-- yollardan kacinilir; cakismayan yollar ayni anda yurutulur (yol verme gerekmez).
-- Miner'lar gerekirse kazar ama bilinen bos hucreleri (tunelleri) tercih eder; loaderlar
-- sadece bilinen bos hucrelerden gider (yol yoksa lider/kollar actikca tekrar denenir).
-- plan: { {slot=, targets={pos,...}, face=, side=}, ... } (oncelik sirasina gore)
-- Donus: true | false, sebep (kalanlar icin eski yontem kullanilir) | nil (iptal)
local function protectedName(n)
  for _, pat in ipairs(cfg.protectedPatterns or {}) do if n:find(pat) then return true end end
  return false
end

-- Diger turtle'lari (ve res'teki rezerve hucreleri) asarak yol bul. Miner kazabilir ama
-- bilinen bos hucreleri tercih eder; loader sadece bilinen bos hucrelerden gider.
-- Donus: path, ulasildi_mi
-- allowTarget: hedef hucre su an baska bir turtle'in olsa da (o gidecek) yol hedefe ulasabilir
function Unit:digPath(m, target, res, maxNodes, allowTarget)
  local occ = {}
  for _, o in pairs(self.ctl.members) do
    if o ~= m and o.pos and U.online(o) then occ[U.key(o.pos)] = true end
  end
  if allowTarget then occ[U.key(target)] = nil end
  local miner = m.kind ~= "loader"
  local isFloor = self.ctl.isFloor
  local function pass(x, y, z)
    local key = x .. "," .. y .. "," .. z
    if occ[key] or (res and res[key]) then return false end
    if isFloor and isFloor(x, y, z) then return false end
    if Map.passable(x, y, z) then return true end
    if not miner then return false end
    local n = Map.get(x, y, z)
    return not (n and protectedName(n))
  end
  local cost = miner and function(x, y, z) return Map.passable(x, y, z) and 1 or 3 end or nil
  return AStar.find(m.pos, target, pass, maxNodes or 4000, cost)
end

function Unit:placeAll(plan, st, timeout)
  local deadline = U.now() + (timeout or 600)
  local moving, stage, fails = {}, {}, {}
  local idleSince = U.now()
  while true do
    if self.state ~= st then return nil end
    -- biten hareketler
    for slot, mv in pairs(moving) do
      local m = self:member(slot)
      if not U.online(m) then moving[slot] = nil
      elseif (m.lastDone or 0) >= mv.id then
        moving[slot] = nil
        if m.lastOk == false then fails[slot] = (fails[slot] or 0) + 1 end
      end
    end
    -- bekleyenler
    local pending, anyMoving = {}, next(moving) ~= nil
    for _, p in ipairs(plan) do
      local m = self:member(p.slot)
      if U.online(m) and m.pos and (fails[p.slot] or 0) < 3 then
        local k = stage[p.slot]
        -- zaten son hedefindeyse ara noktalari (ornegin liderin S2'si) atla
        if not k then k = U.eq(m.pos, p.targets[#p.targets]) and #p.targets + 1 or 1 end
        if not moving[p.slot] then
          while p.targets[k] and U.eq(m.pos, p.targets[k]) do k = k + 1 end
        end
        stage[p.slot] = k
        if p.targets[k] then pending[#pending + 1] = p end
      end
    end
    if #pending == 0 and not anyMoving then
      for slot, n in pairs(fails) do
        if n >= 3 then return false, slot .. " yerine gidemedi (" .. tostring(self:member(slot).lastWhy) .. ")" end
      end
      return true
    end
    if U.now() > deadline then return false, "zaman asimi" end

    -- hareket halindekilerin rezerve ettigi hucreler (duranlardan digPath kacinir)
    local res = {}
    for _, mv in pairs(moving) do for k in pairs(mv.cells) do res[k] = true end end

    local started = false
    for _, p in ipairs(pending) do
      if not moving[p.slot] then
        local m = self:member(p.slot)
        local k = stage[p.slot]
        local tgt = p.targets[k]
        local path, reached = self:digPath(m, tgt, res)
        if reached then
          local cells = { [U.key(m.pos)] = true }
          for _, c in ipairs(path) do
            local ck = U.key(c)
            cells[ck] = true
            res[ck] = true
          end
          local last = (k == #p.targets)
          local id = self.ctl.command(m, "goto", { pos = tgt, path = path,
            face = last and p.face or nil, side = last and p.side or nil })
          moving[p.slot] = { id = id, cells = cells }
          started = true
        end
      end
    end
    if started or anyMoving then idleSince = U.now()
    elseif U.now() - idleSince > 20 then
      local names = {}
      for _, p in ipairs(pending) do names[#names + 1] = p.slot end
      return false, "yol bulunamadi: " .. table.concat(names, ",")
    end
    os.sleep(0.3)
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
  self.s = (rs and rs > 0 and rs < self:routeLen()) and rs or 0
  self.d = 0
  self.ops, self.busy, self.queue, self.queued = {}, {}, {}, {}
  self:log("Deploy: baslangic " .. U.key(self.origin) .. " yon " .. U.dirName(self.heading)
    .. (self.s > 0 and (" (s=" .. self.s .. "'dan devam)") or ""))

  local function fail(why)
    if self.state == st then self:setState("paused", "Deploy basarisiz: " .. why) end
  end

  -- karakolda park etmislerse zemini kazmadan dock sutunundan in
  do
    local o = self.outpost and self.ctl.outposts[self.outpost]
    local f = o and self.ctl.floorOf and self.ctl.floorOf(o)
    if f and self:leaveOutpost(o, f, st) == nil then return end
  end

  -- 0a) Serit donusu (otomatik kazi, yilan desen / alt kata inis): ekip bir onceki seridin
  --     sonunda, yeni formasyon hemen yaninda ve ters yone bakiyor. Herkes ayni anda yerine
  --     gitmeye calisirsa loaderlar (sira ters dondugu icin) birbirinin yolunu tikar. Bunun
  --     yerine lider U cizerek yeni seride gecer ve yerine oturur; tren arkasindan gelir,
  --     loaderlar (M, S1, S2) sirayla tam kendi yerlerinde durur, kollar arkadan yerlesir.
  local turn = self.laneTurn
  self.laneTurn = nil
  if turn and self.kind ~= "solo" and U.manhattan(leader.pos, self:slotPos("leader")) <= 40 then
    local okc = self:convoySafe(self:slotPos("leader"), st, { approach = self.heading, back = 4 }, 8)
    if okc == nil then return end
  -- 0b) Uzaksa (ornegin karakoldan) once konvoyla formasyonun arkasina gel
  elseif self.kind ~= "solo" and U.manhattan(leader.pos, self:slotPos("leader")) > 24 then
    local okc = self:convoySafe(self:worldPos(self.s - 9, self.d), st, { approach = self.heading })
    if okc == nil then return end
  end

  -- 1) Paralel yerlesim: lider loader seridini (S2 -> baslangic) kazarken kollar ayni anda
  --    kendi yerlerine gider; loaderlar yollari acildikca yerlesir.
  local plan = {}
  if self.kind == "solo" then
    plan[1] = { slot = "leader", targets = { self:slotPos("leader") }, face = self.heading }
  else
    plan[1] = { slot = "leader", targets = { self:slotPos("S2"), self:slotPos("leader") }, face = self.heading }
    for _, s in ipairs(Unit.WINGS) do
      plan[#plan + 1] = { slot = s, targets = { self:slotPos(s) }, face = self.heading, side = self:sideScan(s) }
    end
    for _, s in ipairs(Unit.LOADERS) do
      plan[#plan + 1] = { slot = s, targets = { self:slotPos(s) }, face = self.heading }
    end
  end
  local okp, whyp = self:placeAll(plan, st, 600)
  if okp == nil then return end
  if okp then
    self:log("Paralel yerlesim tamam")
  else
    self:log("Paralel yerlesim tamamlanamadi: " .. tostring(whyp) .. "; kalanlar tek tek")
  end

  -- 2) Kalanlar icin eski (sirali) yontem; yerinde olanlar icin bir sey yapmaz
  local id
  if self.kind ~= "solo" and not U.eq(leader.pos, self:slotPos("leader")) then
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
    -- damardaki kol kendi kolonunu kazmiyor (formasyon ileri bakarken): oradaki cevher baska kola
    if not self.busy[slot] and d2 == r and s2 > self.s + f then return true end
  end
  return false
end

-- p'nin yakininda kazilmakta olan damar: ilk giden kolun islemi + bu damarda calisan kol sayisi
function Unit:veinOf(p)
  local main, n = nil, 0
  for _, op in pairs(self.ops) do
    if op.phase == "mining" and U.manhattan(op.ore, p) <= self.cfg.veinRadius then
      n = n + 1
      if not main or (main.joins and not op.joins) then main = op end
    end
  end
  return main, n
end

-- Damara yardima giden kol bu hucreden baslayabilir mi? (baska kolun dibinde / hedefinde degil)
function Unit:crowded(p)
  for _, op in pairs(self.ops) do
    if U.manhattan(op.ore, p) <= 1 then return true end
    local w = self:member(op.wing)
    if w and w.pos and U.manhattan(w.pos, p) <= 2 then return true end
  end
  return false
end

-- Yardimci kolun kalmasi gereken yuklu alan (ana loader ya da damarin yardimci loaderi); yoksa nil
function Unit:joinBox(p, main)
  local M = self:member("M")
  if U.online(M) and M.pos then
    local cov = self:coverBox(M.pos)
    if inBox(p, cov) then return cov end
  end
  local h = main.helper and self:member(main.helper)
  if U.online(h) and h.pos then
    local cov = self:coverBox(h.pos)
    if inBox(p, cov) then return cov end
  end
  return nil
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

-- join: { box = yuklu alan, main = ana islem } verilirse kol baska bir kolun kazdigi damara yardima gider
function Unit:startOp(wing, o, join)
  local R = self.cfg.veinRadius
  local bounds = {
    x1 = o.pos.x - R, x2 = o.pos.x + R, z1 = o.pos.z - R, z2 = o.pos.z + R,
    y1 = o.pos.y - R, y2 = o.pos.y + R,
  }
  local helper
  local M = self:member("M")
  if join then
    local cov = join.box
    bounds.x1 = math.max(bounds.x1, cov.x1); bounds.x2 = math.min(bounds.x2, cov.x2)
    bounds.z1 = math.max(bounds.z1, cov.z1); bounds.z2 = math.min(bounds.z2, cov.z2)
  elseif U.online(M) and M.pos then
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
  -- cevhere formasyondaki turtle'larin icinden degil, etraflarindan git
  local wm = self:member(wing)
  local vpath, vok = self:digPath(wm, o.pos)
  local id = self:issue(wing, "vein", { ore = o.pos, bounds = bounds, max = self.cfg.veinMax, path = vok and vpath or nil })
  self.busy[wing] = true
  if next(self.ops) == nil then self.veinS = self.s end   -- ileri bakis bu adimdan sayilir
  local op = { wing = wing, ore = o.pos, name = o.name, cmd = id, phase = "mining", helper = helper, hcmd = 0, started = U.now(),
    joins = join and join.main.wing or nil, bounds = bounds, sAt = self.s, dAt = self.d }
  if helper then self.busy[helper] = true end
  self.ops[wing] = op
  if join then
    self:log(wing .. " damara yardima gitti (" .. join.main.wing .. " ile): " .. U.short(o.name) .. " @" .. U.key(o.pos))
  else
    self.stats.veins = self.stats.veins + 1
    self:log(wing .. " damara gitti: " .. U.short(o.name) .. " @" .. U.key(o.pos) .. (helper and (" (+" .. helper .. ")") or ""))
  end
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
    else
      local main, n = self:veinOf(o.pos)
      if not main then
        local wing, dist = self:nearestFreeWing(o.pos)
        if wing then
          remove = true
          if dist > self.cfg.veinReach then
            self.stats.skipped = self.stats.skipped + 1
          else
            self:startOp(wing, o)
          end
        end
      elseif n < (self.cfg.veinArms or 6) and not self:crowded(o.pos) then
        -- damar zaten kaziliyor: bostaki kollar da ayni damarin baska hucrelerine yardima gider
        -- (yuklu alan disindaysa ya da kol yoksa hucre sirada bekler, ana kol bitirince bakilir)
        local box = self:joinBox(o.pos, main)
        local wing, dist = self:nearestFreeWing(o.pos)
        if box and wing and dist <= self.cfg.veinReach then
          remove = true
          self:startOp(wing, o, { box = box, main = main })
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
  -- formasyon bu arada (yana kaymadan) ilerlediyse: once ayrildigi yere don, sonra kendi kolonunu
  -- kazarak yetis (koridorda kazilmamis bosluk kalmasin). Yana kaydiysa kolon degisti; duz yol
  -- loaderlarin sirasini kesebilir, normal (turtle'larin etrafindan) donus kullanilir.
  if op.sAt and op.sAt < self.s and op.dAt == self.d and m.pos then
    local back = self:slotPos(op.wing, op.sAt, op.dAt)
    local taken = false
    for _, o in pairs(self.ctl.members) do if o ~= m and o.pos and U.eq(o.pos, back) then taken = true end end
    if not taken and not U.eq(m.pos, back) then
      local path, ok = self:digPath(m, back)
      if ok then
        op.phase = "rejoin"
        op.cmd = self.ctl.command(m, "goto", { pos = back, path = path })
        return
      end
    end
  end
  local home = self:slotPos(op.wing)
  local path, ok = nil, false
  if m.pos then path, ok = self:digPath(m, home) end
  op.cmd = self.ctl.command(m, "goto", { pos = home, path = ok and path or nil, face = self.heading, side = self:sideScan(op.wing) })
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
        if m.lastDone == op.cmd and m.lastOk ~= false and self.ctl.Score then self.ctl.Score.add(m, "veins", 1) end
        self:sendBack(op)
      elseif U.now() - op.started > self.cfg.veinTimeout then
        self:log(op.wing .. " damar zaman asimi, geri cagriliyor")
        self:sendBack(op)
      end
    elseif op.phase == "rejoin" and (m.lastDone or 0) >= op.cmd then
      -- eski yerinden yeni yerine kendi kolonu boyunca (kazarak); formasyon bu arada yana kaydiysa
      -- normal donus
      op.phase = "return"
      local home = self:slotPos(op.wing)
      local path
      if op.dAt == self.d and m.pos then
        path = {}
        for s2 = op.sAt + 1, self.s do path[#path + 1] = self:slotPos(op.wing, s2, self.d) end
        if #path == 0 or U.manhattan(path[1], m.pos) ~= 1 then path = nil end
      end
      if not path and m.pos then
        local p2, ok2 = self:digPath(m, home)
        path = ok2 and p2 or nil
      end
      op.cmd = self.ctl.command(m, "goto", { pos = home, path = path, face = self.heading, side = self:sideScan(op.wing) })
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

-- Miner -> miner komur aktarimi: yakiti azalan ve elinde komuru olmayan bir miner'a,
-- komuru fazla olan baska bir miner yanina gelip komur verir (ajan ver >= 3 gerekir).
local DONOR_KEEP = 8   -- verenin kendine biraktigi en az komur

function Unit:minerDonor(takerSlot)
  local best, bc
  for _, s in ipairs(Unit.MINERS) do
    local g = self:member(s)
    if s ~= takerSlot and U.online(g) and g.pos and not self.busy[s] and (g.ver or 1) >= 3
      and (g.fuelItems or 0) >= DONOR_KEEP + 4 then
      if not bc or g.fuelItems > bc then best, bc = s, g.fuelItems end
    end
  end
  return best
end

function Unit:feedMiners()
  if self.kind == "solo" or U.now() - self.lastFeed < 20 then return false end
  for _, slot in ipairs(Unit.MINERS) do
    local t = self:member(slot)
    if U.online(t) and t.pos and not self.busy[slot] and (t.fuelItems or 0) == 0
      and (t.fuel or 0) < (self.cfg.minerFeedMin or 1000) then
      local ds = self:minerDonor(slot)
      local D = ds and self:member(ds)
      if D then
        -- alicinin yanindaki bos (bilinen hava) hucrelerden verene en yakini
        local occ = {}
        for _, m in pairs(self.ctl.members) do if m.pos then occ[U.key(m.pos)] = true end end
        local best, bd, bdir
        local cands = {
          { 1, 0, 0, 3 }, { -1, 0, 0, 1 }, { 0, 0, 1, 0 }, { 0, 0, -1, 2 }, { 0, 1, 0, "down" }, { 0, -1, 0, "up" },
        }
        for _, c in ipairs(cands) do
          local p = { x = t.pos.x + c[1], y = t.pos.y + c[2], z = t.pos.z + c[3] }
          if not occ[U.key(p)] and Map.passable(p.x, p.y, p.z) then
            local d = U.manhattan(p, D.pos)
            if not bd or d < bd then best, bd, bdir = p, d, c[4] end
          end
        end
        self.lastFeed = U.now()
        if best then
          -- veren miner gerekirse kazarak gelir (kol araligi > 1 iken tuneller arasinda duvar vardir;
          -- bilinen tunellerden dolasmak yerine kisa bir gecit acar)
          local path, reached = self:digPath(D, best, nil, 4000)
          if reached then
            local count = math.min(self.cfg.feedCount or 16, D.fuelItems - DONOR_KEEP)
            self:log(ds .. " -> " .. slot .. " komur aktariyor (" .. count .. ")")
            local home = U.copyPos(D.pos)
            self.busy[ds] = true
            local id = self:issue(ds, "goto", { pos = best, path = path })
            local ok = self:waitAll({ [ds] = id }, 60) and U.eq(D.pos, best)
            if ok then
              id = self:issue(ds, "feed", { dir = bdir, count = count })
              self:waitAll({ [ds] = id }, 30)
            end
            local back = self:digPath(D, home, nil, 4000, true)
            id = self:issue(ds, "goto", { pos = home, path = back })
            self:waitAll({ [ds] = id }, 60)
            self.busy[ds] = nil
            if ok and self.feedFail then self.feedFail[slot] = nil end
            return true
          end
        end
        self:log(slot .. " yakiti az ama " .. ds .. " yanina ulasamiyor")
        self.feedFail = self.feedFail or {}
        self.feedFail[slot] = U.now()
      end
    end
  end
  return false
end

function Unit:recallReason()
  local home = math.abs(self.s) + math.abs(self.d) + 4
  local o = self.outpost and self.ctl.outposts[self.outpost]
  for i, slot in ipairs(self:slotList()) do
    local m = self:member(slot)
    if U.online(m) then
      if m.full then return slot .. " envanteri dolu" end
      local extra = m.pos and U.manhattan(m.pos, self:slotPos(slot)) or 0
      local need = home + extra
      -- karakola bagliysa gercek uzaklik (donus rotasinda rota baslangici karakoldan uzaktadir)
      if o and m.pos then need = math.max(need, U.manhattan(m.pos, o.pos) + 10) end
      if (m.fuel or 0) < need + self.cfg.fuelMargin then
        local canFeed = false
        if IS_LOADER[slot] then
          for ci, cs in ipairs(FEED_CHAIN) do
            if cs == slot then canFeed = self:feederFor(ci) ~= nil end
          end
        elseif (m.fuelItems or 0) > 0
          or (self:minerDonor(slot) and U.now() - ((self.feedFail or {})[slot] or -1e9) > 120) then
          canFeed = true   -- kendi komuru var ya da baska bir miner verebilir (son denemede ulasabildiyse)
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

-- Kollar damardayken formasyon bir adim daha ilerleyebilir mi? (lookAhead)
-- Damardaki kollarin alani ana loaderin (M) yeni yerinde de yuklu kalmali.
function Unit:canLookAhead()
  local la = self.cfg.lookAhead or 0
  if la <= 0 or self.kind == "solo" or not self.veinS then return false end
  if self.s >= self.veinS + la or self.s >= self:routeLen() then return false end
  if self.busy.leader then return false end
  local sw = self.parent and self.ctl.swarms[self.parent]
  if sw and not sw:canAdvance(self) then return false end
  local M = self:member("M")
  if not (U.online(M) and M.pos) or self.busy.M then return false end
  local cov = self:coverBox(self:slotPos("M", self.s + 1, self.d))
  for _, op in pairs(self.ops) do
    if not op.helper then
      local b = op.bounds
      if not b or b.x1 < cov.x1 or b.x2 > cov.x2 or b.z1 < cov.z1 or b.z2 > cov.z2 then return false end
      local w = self:member(op.wing)
      if w and w.pos and not inBox(w.pos, cov) then return false end
    end
  end
  return true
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

-- Yanal kaymada loaderlarin yeni hucreleri kazilmamis olabilir (spread>1 iken kol tunelleri
-- bitisik degil). Loaderlar kazamaz: once lider yeni kolonunda geriye dogru o hucreleri acar.
function Unit:digLoaderLane(ns, nd, st)
  if nd == self.d or self.kind == "solo" or self.busy.leader then return true end
  local L = self:member("leader")
  if not (U.online(L) and L.pos) then return true end
  local need, last = false, 0
  for i, ls in ipairs(Unit.LOADERS) do
    local m = self:member(ls)
    if m and U.online(m) then
      local p = self:slotPos(ls, ns, nd)
      last = i
      if not Map.passable(p.x, p.y, p.z) then need = true end
    end
  end
  if not need then return true end
  local top = self:slotPos("leader", ns, nd)
  local path = { top }
  for i = 1, last do path[#path + 1] = self:slotPos(Unit.LOADERS[i], ns, nd) end
  for i = last - 1, 1, -1 do path[#path + 1] = self:slotPos(Unit.LOADERS[i], ns, nd) end
  path[#path + 1] = top
  local id = self.ctl.command(L, "goto", { pos = top, path = path, face = self.heading })
  local ok, _, why = self:waitAll({ leader = id }, self.cfg.stepTimeout * 2, st)
  if why == "interrupted" then return false end
  if not ok or L.lastOk == false then self:log("Lider loader seridini acamadi: " .. tostring(L.lastWhy)) end
  return true
end

function Unit:formationStep(ns, nd, st)
  if not self:digLoaderLane(ns, nd, st) then return false end
  local lastWhy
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
          -- yerinden uzak kalmis miner (damardan donus vb.): diger turtle'larin etrafindan
          local path
          if m.pos and U.manhattan(m.pos, target) > 1 then
            local p2, ok2 = self:digPath(m, target)
            if ok2 then path = p2 end
          end
          ids[slot] = self.ctl.command(m, "goto", { pos = target, path = path, face = self.heading, side = self:sideScan(slot) })
        end
      end
    end
    local ok, failed, why = self:waitAll(ids, self.cfg.stepTimeout, st)
    if why == "interrupted" then return false end
    local minerFail = {}
    lastWhy = nil
    for _, s in ipairs(failed or {}) do
      if not IS_LOADER[s] then
        minerFail[#minerFail + 1] = s
        lastWhy = s .. ": " .. tostring(self:member(s).lastWhy)
      else self:log(s .. " slotuna ulasamadi: " .. tostring(self:member(s).lastWhy)) end
    end
    if ok and #minerFail == 0 then
      self.s, self.d = ns, nd
      self.stats.steps = self.stats.steps + 1
      return true
    end
    self:log("Adim tekrarlaniyor (" .. attempt .. "): " .. (why or table.concat(minerFail, ",")))
  end
  self:setState("paused", "Formasyon adimi basarisiz, birim durduruldu" .. (lastWhy and (" (" .. lastWhy .. ")") or ""))
  return false
end

function Unit:mineTick()
  local st = "mining"
  local reason = self:recallReason()
  if reason then
    self.autoResume = (self.outpost ~= nil)
    self.returnWhy = reason
    self:setState("recalling", (self.outpost and "Karakola donus (hizmet sonrasi devam): " or "Eve donus: ") .. reason)
    return
  end
  if self:checkOffline() then os.sleep(1); return end

  self:updateOps()
  self:dispatch()
  self:followHelpers()

  if next(self.ops) == nil and (self:feedLoaders() or self:feedMiners()) then return end

  local ns, nd = self.s, self.d
  if next(self.ops) then
    -- damar var: lider o yone dogru ilerler (yanal sapma)
    local td = self:detourTarget()
    if td == self.d then
      -- yanal sapma tamam: kol damarda calisirken formasyon lookAhead blok daha ilerler,
      -- yeni gorulen cevherlere bostaki kollar ayni anda gider
      if not self:canLookAhead() then os.sleep(0.3); return end
      ns = self.s + 1
    else
      nd = self.d + U.sign(td - self.d)
    end
    if self:clashesWithBusy(ns, nd) then os.sleep(0.3); return end
  elseif self.d ~= 0 then
    self.veinS = nil
    -- damar bitti: eski rotaya geri don
    nd = self.d - U.sign(self.d)
  else
    self.veinS = nil
    if self.s >= self:routeLen() then
      self.routeDone = true
      if self.chainNext and self.ctl.autoOn(self) then
        -- otomatik kazi bir sonraki seridi (ya da alt kati) buradan baslatacak
        self.laneTurn = true
        self:setState("ready", "Serit bitti, siradaki serit bekleniyor")
        return
      end
      self.autoResume = false
      self.returnWhy = "Rota tamamlandi"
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
  self.laneTurn = nil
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
    self:finishTrip()
    self:setState("parked", "Birim eve dondu" .. (ok and "" or " (bazi uyeler ulasamadi)"))
  end
end

---------------------------------------------------------------- karakol
-- Karakolda bu birime ayrilan park sirasi (her birime Outpost.PER_UNIT yer)
function Unit:outpostBase(o)
  local names = {}
  for n, u in pairs(self.ctl.units) do if u.outpost == o.name then names[#names + 1] = n end end
  table.sort(names)
  for i, n in ipairs(names) do if n == self.name then return (i - 1) * Outpost.PER_UNIT end end
  return 0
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

---------------------------------------------------------------- karakol zemini
-- Sunuculu karakolda zemin katmani (dock.y-1) sadece dock sutunundan gecilir (bkz. lib/outpost.lua).
-- Gelis: lider galeriyi (y-3, seridin alti) ve sutunu kazar; diger miner'lar kendi katlarinda
-- gelip kendi ceplerine (galerinin yani, k. park yerinin alti) cikar, sirayla galeriden sutuna,
-- oradan dock'a ve park yerine gider. Gidis: tersi (park -> dock -> sutun -> galeri -> cep).
local function cat(...)
  local r = {}
  for _, t in ipairs({ ... }) do for _, c in ipairs(t) do r[#r + 1] = c end end
  return r
end

-- Galeride dock sutunundan her loader cebine ugrayip dock sutununa donen yol (baslangic haric)
local function loaderTour(o, ks)
  local G = Outpost.galleryY(o)
  local p, cur = {}, 0
  table.sort(ks)
  for _, k in ipairs(ks) do
    if k > cur then
      for _, c in ipairs(Outpost.underRun(o, cur + 1, k, G)) do p[#p + 1] = c end
      cur = k
    end
    p[#p + 1] = Outpost.pocket(o, k, G)
    p[#p + 1] = Outpost.under(o, k, G)
  end
  if cur > 0 then
    for _, c in ipairs(Outpost.underRun(o, cur - 1, 0, G)) do p[#p + 1] = c end
  end
  return p
end

-- Karakolda (zeminin ustunde) duran turtle'in dock'a yolu; bilinmeyen yerdeyse nil
local function toDock(o, pos)
  local where, j = Outpost.locate(o, pos)
  if where == "dock" then return {} end
  if where == "lane" then return Outpost.route(o, { pos = pos, j = j }, { pos = Outpost.lane(o, 0), j = 0 }) end
  if where == "park" then return Outpost.pathToDock(o, j) end
  return nil
end

-- Dock'tan asagi, k. turtle'in galerideki cebine. Baslangic haric.
local function exitPath(o, k)
  local G = Outpost.galleryY(o)
  return cat(Outpost.column(o, o.pos.y - 1, G), Outpost.underRun(o, 1, k, G), { Outpost.pocket(o, k, G) })
end

-- Galerideki cepten dock'a. Baslangic haric.
local function entryPath(o, k)
  local G = Outpost.galleryY(o)
  return cat(Outpost.underRun(o, k, 0, G), Outpost.column(o, G + 1, o.pos.y))
end

local function aboveFloor(f, p)
  return p and p.y > f.y and math.abs(p.x - f.x) <= f.r and math.abs(p.z - f.z) <= f.r
end

-- Karakolda (zeminin ustunde) duran uyeleri dock sutunundan zeminin altina indir.
-- only: verilirse sadece bu slotlar. Donus: true | nil (iptal)
function Unit:leaveOutpost(o, f, st, only)
  local base = self:outpostBase(o)
  local miners, loaders, k = {}, {}, {}
  local n = 0
  for _, slot in ipairs(self:slotList()) do
    local m = self:member(slot)
    if U.online(m) and m.pos then
      n = n + 1
      k[slot] = base + n
      if aboveFloor(f, m.pos) and (not only or only[slot]) then
        if IS_LOADER[slot] then loaders[#loaders + 1] = slot else miners[#miners + 1] = slot end
      end
    end
  end
  if #miners + #loaders == 0 then return true end
  self:log(("Karakoldan dock sutunuyla iniliyor (%d turtle)"):format(#miners + #loaders))
  local ks = {}
  for _, ls in ipairs(loaders) do ks[#ks + 1] = k[ls] end
  -- Herkes ayni yone gider (park -> serit -> dock -> sutun -> galeri -> cep): tren gibi ayni anda.
  -- Sadece ilk miner loader ceplerini kazarken galeride geri doner; o once tek basina iner.
  local function cmdFor(slot, out)
    local m = self:member(slot)
    local pre, via = toDock(o, m.pos), nil
    if not pre then
      if IS_LOADER[slot] then
        local reached
        pre, reached = self:path(m, Outpost.lane(o, 0), 20000, true)
        if not reached then
          self:log(slot .. " dock'a bilinen yol yok; yerlesirken tekrar denenecek")
          return nil
        end
      else
        pre, via = {}, { Outpost.lane(o, 0) }
      end
    end
    return { pos = out[#out], path = cat(pre, out), via = via }
  end
  local function run(list)
    if not self:lockDock(o, st) then return nil end
    local ids, dest = {}, {}
    for _, e in ipairs(list) do
      local c = cmdFor(e.slot, e.out)
      if c then ids[e.slot] = self:issue(e.slot, "goto", c); dest[e.slot] = c.pos end
    end
    if next(ids) then self:waitAll(ids, 900, st) end
    if o.lockedBy == self.name then o.lockedBy = nil end
    if self.state ~= st then return nil end
    for slot, p in pairs(dest) do
      local m = self:member(slot)
      if not U.eq(m.pos, p) then self:log(slot .. " karakoldan inemedi: " .. tostring(m.lastWhy)) end
    end
    return true
  end
  local batch = {}
  for i, slot in ipairs(miners) do
    if i == 1 and #ks > 0 then
      local G = Outpost.galleryY(o)
      local out = cat(Outpost.column(o, o.pos.y - 1, G), loaderTour(o, ks),
        Outpost.underRun(o, 1, k[slot], G), { Outpost.pocket(o, k[slot], G) })
      if run({ { slot = slot, out = out } }) == nil then return nil end
    else
      batch[#batch + 1] = { slot = slot, out = exitPath(o, k[slot]) }
    end
  end
  for _, slot in ipairs(loaders) do batch[#batch + 1] = { slot = slot, out = exitPath(o, k[slot]) } end
  if #batch > 0 and run(batch) == nil then return nil end
  return true
end

-- Zeminli karakola gelis (lider + miner'lar). Donus: true | nil (iptal / basarisiz)
function Unit:floorArrive(o, f, st, idx, order, maxK, fail)
  local Y, G = o.pos.y, Outpost.galleryY(o)
  local function atPark(slot)
    local m = self:member(slot)
    return m and m.pos and U.eq(m.pos, Outpost.park(o, idx[slot]))
  end
  -- karakolda ama kendi park yerinde olmayanlar once asagi insin
  local stray = {}
  local any = false
  for _, slot in ipairs(order) do
    if not atPark(slot) and aboveFloor(f, self:member(slot).pos) then stray[slot] = true; any = true end
  end
  if any and self:leaveOutpost(o, f, st, stray) == nil then return nil end

  -- 1) Lider: galeri (seridin sonundan dock sutununa), sutun, serit, loader park yerleri ve cepleri
  local leader = self:member("leader")
  if U.online(leader) and idx.leader and not atPark("leader") then
    local far = Outpost.under(o, maxK + 2, G)
    local id = self:issue("leader", "goto", { pos = far })
    if not self:waitAll({ leader = id }, 1800, st) or not U.eq(leader.pos, far) then
      return fail("lider karakolun altina varamadi (" .. tostring(leader.lastWhy) .. ")")
    end
    if not self:lockDock(o, st) then return nil end
    id = self:issue("leader", "goto", { pos = Outpost.lane(o, 0),
      path = cat(Outpost.underRun(o, maxK + 1, 0, G), Outpost.column(o, G + 1, Y)) })
    if not self:waitAll({ leader = id }, 600, st) or not U.eq(leader.pos, Outpost.lane(o, 0)) then
      return fail("lider dock sutunundan cikamadi (" .. tostring(leader.lastWhy) .. ")")
    end
    local dock0 = { pos = Outpost.lane(o, 0), j = 0 }
    if maxK >= 1 then
      local endL = { pos = Outpost.lane(o, maxK), j = maxK }
      id = self:issue("leader", "goto", { pos = endL.pos, path = Outpost.route(o, dock0, endL) })
      if not self:waitAll({ leader = id }, 300, st) then return fail("lider seridi kazamadi") end
      id = self:issue("leader", "goto", { pos = dock0.pos, path = Outpost.route(o, endL, dock0) })
      if not self:waitAll({ leader = id }, 300, st) then return fail("lider dock'a donemedi") end
    end
    local ks = {}
    for _, ls in ipairs(Unit.LOADERS) do
      if idx[ls] then
        ks[#ks + 1] = idx[ls]
        id = self:issue("leader", "goto", { pos = Outpost.park(o, idx[ls]), path = Outpost.pathFromDock(o, idx[ls]) })
        if not self:waitAll({ leader = id }, 300, st) then return fail("loader park yeri kazilamadi") end
        id = self:issue("leader", "goto", { pos = dock0.pos, path = Outpost.pathToDock(o, idx[ls]) })
        if not self:waitAll({ leader = id }, 300, st) then return fail("lider dock'a donemedi") end
      end
    end
    if #ks > 0 then
      -- loaderlarin karakoldan inerken kullanacagi galeri cepleri
      id = self:issue("leader", "goto", { pos = dock0.pos,
        path = cat(Outpost.column(o, Y - 1, G), loaderTour(o, ks), Outpost.column(o, G + 1, Y)) })
      if not self:waitAll({ leader = id }, 600, st) then return fail("loader cepleri kazilamadi") end
    end
    id = self:issue("leader", "goto", { pos = Outpost.park(o, idx.leader), path = Outpost.pathFromDock(o, idx.leader), face = o.dir })
    if not self:waitAll({ leader = id }, 300, st) then return fail("lider park edemedi") end
    if o.lockedBy == self.name then o.lockedBy = nil end
  end

  -- 2) Diger miner'lar: kendi katlarinda gelip galerideki ceplerine (ayni anda), sonra sirayla
  --    galeriden sutuna ve park yerine
  local ids, wait = {}, {}
  for _, slot in ipairs(order) do
    if slot ~= "leader" and not IS_LOADER[slot] and not atPark(slot) then
      local m = self:member(slot)
      local k = idx[slot]
      local cy = Outpost.layerY(o, k)
      local pk = Outpost.pocket(o, k, G)
      wait[#wait + 1] = slot
      ids[slot] = self:issue(slot, "goto", { pos = pk,
        via = { { x = m.pos.x, y = cy, z = m.pos.z }, { x = pk.x, y = cy, z = pk.z } } })
    end
  end
  if next(ids) and not self:waitAll(ids, 1800, st) and self.state ~= st then return nil end
  -- cepten park yerine: hepsi ayni yone (galeri -> sutun -> dock -> serit -> park), ayni anda
  for _ = 1, 3 do
    local ids, any = {}, false
    if not self:lockDock(o, st) then return nil end
    for _, slot in ipairs(wait) do
      local m = self:member(slot)
      local k = idx[slot]
      local pocket = Outpost.pocket(o, k, G)
      if U.online(m) and m.pos and not atPark(slot) then
        any = true
        if U.eq(m.pos, pocket) then
          ids[slot] = self:issue(slot, "goto", { pos = Outpost.park(o, k), face = o.dir,
            path = cat(entryPath(o, k), Outpost.pathFromDock(o, k)) })
        end
      end
    end
    if next(ids) then self:waitAll(ids, 900, st) end
    if o.lockedBy == self.name then o.lockedBy = nil end
    if self.state ~= st then return nil end
    if not any then break end
    -- cebine varamamis olanlar tekrar cebe
    ids = {}
    for _, slot in ipairs(wait) do
      local m = self:member(slot)
      local pocket = Outpost.pocket(o, idx[slot], G)
      if U.online(m) and m.pos and not atPark(slot) and not U.eq(m.pos, pocket) then
        ids[slot] = self:issue(slot, "goto", { pos = pocket })
      end
    end
    if next(ids) and not self:waitAll(ids, 600, st) and self.state ~= st then return nil end
  end
  for _, slot in ipairs(wait) do
    if not atPark(slot) then self:log(slot .. " park yerine varamadi: " .. tostring(self:member(slot).lastWhy)) end
  end
  return true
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
      local okc = self:convoySafe(near, st, { order = a .. "y" .. b })
      if okc == nil then return end
    end
  end
  local leader = self:member("leader")
  local function fail(why)
    if o.lockedBy == self.name then o.lockedBy = nil end
    if self.state == st then self:setState("paused", "Karakola donus basarisiz: " .. why) end
  end

  local floor = self.ctl.floorOf and self.ctl.floorOf(o)
  if floor then
    if not self:floorArrive(o, floor, st, idx, order, maxK, fail) then return end
  else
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
  self:finishTrip()
  if self.autoResume and not self.parent then
    self.autoResume = false
    self.autoStart = true
    self:setState("deploying", "Karakolda hizmet bitti, kaldigi yerden devam ediyor")
  else
    self:setState("parked", "Karakolda park etti: " .. o.name)
  end
end

return Unit
