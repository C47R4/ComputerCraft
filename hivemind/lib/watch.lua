-- Gozcu (watchdog): turtle'lar kolayca kaybolabilir (yuklu olmayan chunk'ta kalmak, bir iste
-- takilmak, yakitin bitmesi...). Kontrolcu birkac saniyede bir her seyi kontrol eder ve sorunlari
-- "uyari" olarak listeler. Uyarilar panelde (ust bar + birim kartinda), terminalde ('alerts')
-- ve log'da gorunur. Kritik uyarilar varsa bilgisayara bagli hoparlor (speaker) ses cikarir,
-- Advanced Peripherals chatBox varsa oyun sohbetine de yazilir.
--
-- Her uyarinin sabit bir anahtari vardir; kosul bir sure (after) devam etmezse uyari acilmaz
-- (anlik dalgalanmalar gurultu yapmasin). Kosul ortadan kalkinca uyari kendiliginden kapanir.
local U = require("lib.util")
local Outpost = require("lib.outpost")

local W = { alerts = {}, list = {}, cand = {}, acked = {}, lastNotify = 0 }

W.SEV = { crit = 3, warn = 2, info = 1 }
local ACTIVE = { mining = true, deploying = true, recalling = true }

-- Komut basina "takildi" sayilma suresi (sn)
local OP_LIMIT = { ["goto"] = 240, follow = 300, service = 180, park = 240, feed = 60, approach = 240, vein = 480 }

local function label(m)
  return ("#%d %s"):format(m.id, m.slot and (m.unit .. "/" .. m.slot) or (m.kind or "?"))
end

-- Konum yuklu alanda mi? (bir loader'in chunk alani ya da bir karakolun cevresi)
function W.inLoadedArea(ctl, pos)
  if not pos then return false end
  local cx, cz = U.chunk(pos)
  for _, m in pairs(ctl.members) do
    if m.kind == "loader" and m.pos and U.online(m) then
      local u = m.unit and ctl.units[m.unit]
      local R = (u and u.cfg.loaderRadius) or 1
      local lx, lz = U.chunk(m.pos)
      if math.abs(lx - cx) <= R and math.abs(lz - cz) <= R then return true end
    end
  end
  for _, o in pairs(ctl.outposts) do
    if o.pos then
      local ox, oz = U.chunk(o.pos)
      if math.abs(ox - cx) <= 1 and math.abs(oz - cz) <= 1 then return true end
    end
  end
  return false
end

-- Bir birimin loaderlarinin yukledigi alanda mi?
local function inUnitCover(u, pos)
  local cx, cz = U.chunk(pos)
  local R = u.cfg.loaderRadius or 1
  local any = false
  for _, s in ipairs({ "M", "S1", "S2" }) do
    local l = u:member(s)
    if l and l.pos and U.online(l) then
      any = true
      local lx, lz = U.chunk(l.pos)
      if math.abs(lx - cx) <= R and math.abs(lz - cz) <= R then return true end
    end
  end
  return not any   -- cevrimici loader yoksa bu kontrol anlamsiz (cevrimdisi uyarisi zaten var)
end

local function nearOutpost(ctl, pos)
  for _, o in pairs(ctl.outposts) do
    if o.pos and U.manhattan(o.pos, pos) <= 48 then return true end
  end
  return false
end

-- Kontrolleri calistir: bulunan sorunlar -> found[key] = {sev, text, ent, pos, hint, after}
local function collect(ctl)
  local now = U.now()
  local found = {}
  local function add(key, sev, text, opt)
    opt = opt or {}
    found[key] = { key = key, sev = sev, text = text, ent = opt.ent, pos = opt.pos, hint = opt.hint, after = opt.after or 0,
      mid = opt.mid }
  end

  ------------------------------------------------ turtle'lar
  for id, m in pairs(ctl.members) do
    local u = m.unit and ctl.units[m.unit]
    if u then
      local top = u.parent and ctl.swarms[u.parent] or u
      local ent = top.name
      local active = ACTIVE[u.state]
      if not U.online(m) then
        if m.lastSeen == nil then
          if active then
            add("never:" .. id, "warn", label(m) .. " hic baglanmadi (acik mi? modem var mi?)", { ent = ent, mid = id })
          end
        else
          local off = now - m.lastSeen
          local loaded = W.inLoadedArea(ctl, m.pos)
          local where = m.pos and (" son konum " .. U.key(m.pos)) or ""
          local hint = loaded and "Turtle kapanmis ya da modemi kopmus olabilir. Yanina gidip kontrol edin."
            or "Yuklu olmayan bir chunk'ta kalmis olabilir. Yanina gidin: chunk yuklenince turtle acilir ve kaldigi yerden devam eder."
          if active then
            add("off:" .. id, off > 60 and "crit" or "warn",
              ("%s %s'dir sinyal vermiyor%s%s"):format(label(m), U.dur(off), where, loaded and "" or " (chunk disi?)"),
              { ent = ent, pos = m.pos, hint = hint, mid = id })
          elseif off < 6 * 3600 then
            add("off:" .. id, "info", ("%s cevrimdisi (%s)%s"):format(label(m), U.dur(off), where),
              { ent = ent, pos = m.pos, hint = hint, mid = id })
          end
        end
      else
        if not m.pos then
          add("nopos:" .. id, "warn", label(m) .. " konumunu bilmiyor (GPS kulesi calisiyor mu?)", { ent = ent, after = 10, mid = id })
        end
        -- bir iste takili: komut uzun suredir bitmedi ve turtle yerinden kipirdamiyor
        if m.pending and m.cmdAt then
          local lim = OP_LIMIT[m.cmdOp or ""] or 240
          if m.cmdOp == "vein" and u.cfg.veinTimeout then lim = u.cfg.veinTimeout + 60 end
          local busy, still = now - m.cmdAt, now - math.max(m.movedAt or 0, m.cmdAt)
          if busy > lim and still > 120 then
            add("stuck:" .. id, busy > lim * 2.5 and "crit" or "warn",
              ("%s %s'dir '%s' isinde takili, %s'dir kipirdamiyor"):format(label(m), U.dur(busy), tostring(m.cmdOp), U.dur(still)),
              { ent = ent, pos = m.pos, mid = id,
                hint = "Onu bir sey tikiyor olabilir (baska turtle, korunan blok, sivi). Etrafini kontrol edin." })
          end
        end
        if m.failAt and now - m.failAt < 180 and tostring(m.failWhy):find("chunk") then
          add("unloaded:" .. id, "crit", ("%s yuklu olmayan bir chunk'a giremiyor (%s)"):format(label(m), m.pos and U.key(m.pos) or "?"),
            { ent = ent, pos = m.pos, mid = id,
              hint = u.kind == "solo" and "Solo ekibin loader'i yok: kazdigi alanin chunk'lari yuklu olmali (chunk loader koyun ya da rota uzunlugunu kisaltin)."
                or "Loaderlar geride kalmis ya da loaderRadius, Advanced Peripherals ayarindan buyuk olabilir." })
        end
        if (m.failStreak or 0) >= 4 then
          add("fail:" .. id, "warn", ("%s art arda %d komutu basaramadi: %s"):format(label(m), m.failStreak, tostring(m.failWhy)),
            { ent = ent, pos = m.pos, mid = id })
        end
        if type(m.fuel) == "number" and m.fuel < 150 and (m.fuelItems or 0) == 0 and (active or m.fuel == 0) then
          add("fuel:" .. id, "crit", m.fuel == 0 and (label(m) .. " yakiti BITTI, hareket edemez")
            or (("%s yakiti bitmek uzere (%d), yaninda komur yok"):format(label(m), m.fuel)),
            { ent = ent, pos = m.pos, mid = id, hint = "Yanina gidip komur verin ya da ekibi karakola dondurun." })
        end
        if m.full and u.state == "mining" then
          add("full:" .. id, "warn", label(m) .. " envanteri dolu", { ent = ent, after = 90, mid = id })
        end
        -- formasyondaki miner loaderlarin yukledigi alanin disina cikti
        if u.kind == "group" and (u.state == "mining" or u.state == "deploying") and m.kind ~= "loader" and m.pos
          and not inUnitCover(u, m.pos) and not nearOutpost(ctl, m.pos) then
          add("cover:" .. id, "warn", label(m) .. " loaderlarin yukledigi alanin disinda (" .. U.key(m.pos) .. ")",
            { ent = ent, pos = m.pos, after = 20, mid = id,
              hint = "Chunk yuklu degilse turtle donar. loaderRadius ayari Advanced Peripherals ayariyla ayni mi?" })
        end
        if (m.ver or 1) < 5 then
          add("ver:" .. id, "info", label(m) .. " eski ajan surumu (" .. tostring(m.ver) .. "): 'update' ile guncelleyin",
            { ent = ent, mid = id })
        end
      end
    end
  end

  ------------------------------------------------ birimler
  for name, u in pairs(ctl.units) do
    local top = u.parent and ctl.swarms[u.parent] or u
    local auto = ctl.autoOn(u)
    if ACTIVE[u.state] then
      local last, any = 0, false
      for _, s in ipairs(u:slotList()) do
        local m = u:member(s)
        if U.online(m) then any = true; last = math.max(last, m.movedAt or 0) end
      end
      last = math.max(last, u.stateAt or 0)
      if any and now - last > 240 then
        add("idle:" .. name, now - last > 600 and "crit" or "warn",
          ("%s %s'dir hic hareket etmiyor (durum: %s)"):format(name, U.dur(now - last), u.state),
          { ent = top.name, hint = tostring(u.msg) })
      end
      local inState = now - (u.stateAt or now)
      if u.state == "deploying" and inState > 1200 then
        add("slowdep:" .. name, "warn", name .. " " .. U.dur(inState) .. "'dir yerlesemedi", { ent = top.name, hint = tostring(u.msg) })
      elseif u.state == "recalling" and inState > 2400 then
        add("slowret:" .. name, "warn", name .. " " .. U.dur(inState) .. "'dir karakola donemedi", { ent = top.name, hint = tostring(u.msg) })
      end
    elseif u.state == "error" then
      add("err:" .. name, "crit", name .. " HATA: " .. tostring(u.msg), { ent = top.name })
    elseif u.state == "paused" and auto then
      add("paused:" .. name, "crit", name .. " takildi: " .. tostring(u.msg), { ent = top.name, after = 10,
        hint = "Otomatik kazi birkac kez yeniden dener; olmazsa bu rotayi atlar." })
    elseif u.state == "paused" and not u.parent and tostring(u.msg):find("basarisiz") then
      add("paused:" .. name, "warn", name .. " durdu: " .. tostring(u.msg), { ent = name })
    end
  end
  for name, sw in pairs(ctl.swarms) do
    if sw.state == "paused" and ctl.autoOn(sw) then
      add("paused:" .. name, "crit", name .. " takildi: " .. tostring(sw.msg), { ent = name, after = 10 })
    end
  end

  ------------------------------------------------ otomatik kazi
  for _, e in ipairs(ctl.autoEntities()) do
    local A = e.auto
    if (A.retries or 0) >= 1 then
      add("autoretry:" .. e.name, "warn", ("%s: rota yeniden deneniyor (%d. deneme)"):format(e.name, A.retries), { ent = e.name,
        hint = "Son durum: " .. tostring(e.msg) })
    end
  end

  ------------------------------------------------ kontrolcu diski
  local free = ctl.freeSpace and ctl.freeSpace()
  local diskHint = "Kontrolcunun diski doluyor. Kalici cozum: oyun ayari computercraft-server.toml icinde computer_space_limit degerini artirin (varsayilan 1 MB). Hemen yer acmak icin: /hivemind/log.old.txt silinebilir."
  if ctl.diskErr then
    add("disk", "crit", "Kontrolcu diske yazamiyor: " .. ctl.diskErr, { hint = diskHint })
  elseif free and free < 16 * 1024 then
    add("disk", "crit", ("Kontrolcu diski neredeyse dolu (%d KB bos)"):format(math.floor(free / 1024)), { hint = diskHint })
  elseif free and free < 80 * 1024 then
    add("disk", "warn", ("Kontrolcu diski doluyor (%d KB bos)"):format(math.floor(free / 1024)), { hint = diskHint })
  end

  ------------------------------------------------ karakollar
  local used = {}
  for _, u in pairs(ctl.units) do if u.outpost then used[u.outpost] = true end end
  for _, sw in pairs(ctl.swarms) do if sw.outpost then used[sw.outpost] = true end end
  for name in pairs(used) do
    local o = ctl.outposts[name]
    if o then
      if o.server and (not o.lastSeen or now - o.lastSeen > 30) then
        add("srv:" .. name, "warn", "Karakol " .. name .. " sunucusu cevrimdisi", { pos = o.pos,
          hint = "Karakol bilgisayari kapali ya da chunk'i yuklu degil. Turtle'lar hizmet alamayabilir." })
      end
      if o.server and o.status and o.status.warn then
        add("srvwarn:" .. name, "warn", "Karakol " .. name .. ": " .. tostring(o.status.warn), { pos = o.pos })
      end
      if o.lockedBy and now - (o.lockedAt or now) > 600 then
        add("lane:" .. name, "warn", ("Karakol %s yol agi %s'dir kilitli (%s)"):format(name, U.dur(now - o.lockedAt), tostring(o.lockedBy)),
          { pos = o.pos })
      end
      for _, p in ipairs(Outpost.points(o)) do
        if p.type == "fuel" and p.stock and p.stock <= 0 then
          add("fuelpt:" .. name .. ":" .. tostring(p.id), "warn", ("Karakol %s yakit noktasi #%s bos"):format(name, tostring(p.id)),
            { pos = p.pos, hint = "Yakit sandigina komur koyun." })
        end
      end
    end
  end
  return found
end

-- Bildirim: hoparlor + sohbet (varsa)
local function notify(ctl, list)
  if not peripheral then return end
  local sp = peripheral.find("speaker")
  if sp then pcall(sp.playNote, "bell", 3, 12); pcall(sp.playNote, "bell", 3, 8) end
  local cb = peripheral.find("chatBox")
  if cb and U.now() - W.lastNotify > 20 then
    W.lastNotify = U.now()
    local msg = list[1].text .. (#list > 1 and (" (+" .. (#list - 1) .. " uyari)") or "")
    pcall(cb.sendMessage, msg, "Hivemind")
  end
end

function W.tick(ctl)
  local now = U.now()
  local found = collect(ctl)
  local newCrit = {}
  -- yeni / devam eden
  for key, a in pairs(found) do
    local cur = W.alerts[key]
    if cur then
      cur.sev, cur.text, cur.pos, cur.hint, cur.ent, cur.mid = a.sev, a.text, a.pos, a.hint, a.ent, a.mid
    else
      W.cand[key] = W.cand[key] or now
      if now - W.cand[key] >= a.after then
        a.since = now
        W.alerts[key] = a
        W.cand[key] = nil
        ctl.log("UYARI: " .. a.text)
        if a.sev == "crit" then newCrit[#newCrit + 1] = a end
      end
    end
  end
  -- kapananlar
  for key, a in pairs(W.alerts) do
    if not found[key] then
      W.alerts[key] = nil
      W.acked[key] = nil
      if a.sev ~= "info" then ctl.log("Cozuldu: " .. a.text) end
    end
  end
  for key in pairs(W.cand) do if not found[key] then W.cand[key] = nil end end
  -- sirali liste (once kritik, sonra en yeni)
  local list = {}
  for _, a in pairs(W.alerts) do list[#list + 1] = a end
  table.sort(list, function(a, b)
    if W.SEV[a.sev] ~= W.SEV[b.sev] then return W.SEV[a.sev] > W.SEV[b.sev] end
    return a.since > b.since
  end)
  W.list = list
  if #newCrit > 0 then pcall(notify, ctl, newCrit) end
end

-- Gorunen (gizlenmemis) uyarilar; ent verilirse o birime/suruye ait olanlar
function W.visible(ent, minSev)
  local r = {}
  for _, a in ipairs(W.list) do
    if not W.acked[a.key] and (not ent or a.ent == ent) and W.SEV[a.sev] >= (minSev or 1) then r[#r + 1] = a end
  end
  return r
end

-- En yuksek seviye ve sayi (info haric)
function W.summary()
  local n, top = 0, nil
  for _, a in ipairs(W.list) do
    if not W.acked[a.key] and a.sev ~= "info" then
      n = n + 1
      if not top or W.SEV[a.sev] > W.SEV[top] then top = a.sev end
    end
  end
  return n, top
end

function W.ack(key) W.acked[key] = true end

return W
