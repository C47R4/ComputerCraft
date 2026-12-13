-- Isinlanma / asansor kontrolcusu
-- Barreldaki minecart contraption'lari monitorde listeler. Dokunulani dispensera koyar.
-- Dispenser contraption'i atar, birkac saniye sonra hopper onu barrela geri dondurur.
--
-- Baglanti: barrel ve dispenser kablolu modemle (wired modem + kablo) bilgisayara bagli olmali.
-- Monitor yanda ya da ayni agda olabilir.
--
-- Bilgisayar klavyesinden komutlar:
--   ad <no> <isim>   o siradaki contraption'a isim ver (kaydedilir)
--   sil <no>         verilen ismi sil
--   liste            numaralari yazdir
--   iptal            siradaki secimi iptal et
--   cik              programi kapat
--
-- Sira: monitorden ve uzaktan gelen her secim tek bir "sira"ya yazilir; yeni secim eskisinin yerine
-- gecer (spam makineyi bozmaz, en son basilan kalir). Siradaki yer ancak sistem bostayken, bilinen
-- butun contraption'lar barreldayken ve dispenser bosken gonderilir.
--
-- Uzaktan kontrol (rednet, protokol "teleport"). Bilgisayarda kablosuz/ender modem olmali.
-- Istek -> cevap:
--   {t="find"}                    -> {t="here", name=<baslik>}
--   {t="list"}                    -> {t="list", name, busy=<isim|nil>, last=<isim|nil>,
--                                     queued=<siradaki isim|nil>, waiting=<bekleme nedeni|nil>,
--                                     items={ {i=1, key=.., name=.., here=barrelda mi,
--                                              ready=secilirse hemen gider mi}, ... }}
--   {t="go", i=<no>|key=..|name=..} -> {t="go", ok=true|false, queued=true|false, name=.., err=..}
--                                     ok=true, queued=true: siraya kondu, uygun olunca gidecek
--   {t="cancel"}                  -> {t="cancel", ok=true}  (sirayi bosaltir)
-- Son 30 sn icinde istek gonderenlere durum degisince (gonderim, donus, sira, yeni contraption)
-- istenmeden de {t="list", ...} gonderilir. ready=true: secilirse hemen gider.

local CFG_FILE = "/teleport.cfg"
local DEFAULT_NAMES = { ["Minecart Contraption"] = true, ["Minecart"] = true }

local cfg = {
  barrel = nil,      -- peripheral adi; nil ise kendisi bulur
  dispenser = nil,
  monitor = nil,
  title = "ISINLANMA", -- monitordeki baslik (ornek "ASANSOR")
  scale = nil,       -- monitor yazi boyutu; nil ise 0.5
  cols = 3,          -- dugme sutunu sayisi
  btnW = nil,        -- dugme genisligi; nil ise sutunlara gore hesaplanir
  btnH = 3,          -- dugme yuksekligi
  redstone = nil,    -- ornek "back": koyduktan sonra bu yandan kisa sinyal verir
  wait = 15,         -- dispenser bosalana kadar en fazla bu kadar saniye bekle
  names = {},        -- [anahtar] = isim
  allow = nil,       -- uzaktan izinli bilgisayar ID'leri, ornek {12, 15}; nil ise herkes
}

local function loadCfg()
  if not fs.exists(CFG_FILE) then return end
  local f = fs.open(CFG_FILE, "r")
  local t = textutils.unserialize(f.readAll() or "")
  f.close()
  if type(t) == "table" then
    for k, v in pairs(t) do cfg[k] = v end
    if type(cfg.names) ~= "table" then cfg.names = {} end
  end
end

local function saveCfg()
  local f = fs.open(CFG_FILE, "w")
  f.write(textutils.serialize(cfg))
  f.close()
end

local function findByType(name, ...)
  if name and peripheral.isPresent(name) then return peripheral.wrap(name), name end
  for _, t in ipairs({ ... }) do
    local p = peripheral.find(t)
    if p then return p, peripheral.getName(p) end
  end
end

loadCfg()

local barrel, barrelName = findByType(cfg.barrel, "minecraft:barrel")
local disp, dispName = findByType(cfg.dispenser, "minecraft:dispenser")
local mon, monName = findByType(cfg.monitor, "monitor")
if not barrel then error("Barrel bulunamadi. Kablolu modemle bagla.", 0) end
if not disp then error("Dispenser bulunamadi. Kablolu modemle bagla.", 0) end
if not mon then error("Monitor bulunamadi.", 0) end

-- ---------------------------------------------------------------------------
-- Barrel icerigi

-- CC, Latin-1 harfleri tek bayt verir (O umlaut = 214). Monitore ASCII karsiligini yaz.
-- s, g, i (noktasiz) gibi harfler CC'den zaten "?" olarak gelir.
local LATIN = setmetatable({
  ["\199"] = "C", ["\214"] = "O", ["\220"] = "U",
  ["\231"] = "c", ["\246"] = "o", ["\252"] = "u",
}, { __index = function() return "?" end })

-- Barrelda bir kez gorulen her contraption hatirlanir (yalniz bellekte; bilgisayar
-- yeniden baslayinca liste sifirlanir). Barrelda olmayan listede kalir ama basilamaz.
local items = {}        -- { key, label, present, slot }
local byKey = {}        -- [key] = items'taki kayit
local detailCache = {}  -- [slot.."|"..key] = displayName

-- Ayni turden contraption'lari ayirmak icin nbt ozeti kullanilir; yoksa slot numarasi.
local function itemKey(it, slot)
  if it.nbt then return it.name .. "|" .. it.nbt end
  return it.name .. "|slot" .. slot
end

local function cleanLabel(s)
  return (s:gsub("[\128-\255]", LATIN):gsub("[^%w%p ]", "?"))
end

local function scan()
  local ok, list = pcall(barrel.list)
  if not ok or type(list) ~= "table" then return false end
  local seen, dup = {}, {}
  local slots = {}
  for slot in pairs(list) do slots[#slots + 1] = slot end
  table.sort(slots)
  for _, e in ipairs(items) do e.present, e.slot = false, nil end
  for _, slot in ipairs(slots) do
    local it = list[slot]
    local key = itemKey(it, slot)
    dup[key] = (dup[key] or 0) + 1
    if dup[key] > 1 then key = key .. "#" .. dup[key] end
    local ck = slot .. "|" .. key
    local dn = detailCache[ck]
    if dn == nil then
      local okd, d = pcall(barrel.getItemDetail, slot)
      dn = (okd and d and d.displayName) or it.name
      detailCache[ck] = dn
    end
    seen[ck] = true
    local e = byKey[key]
    if not e then
      e = { key = key }
      items[#items + 1] = e
      byKey[key] = e
    end
    e.present, e.slot, e.dn = true, slot, dn
  end
  for ck in pairs(detailCache) do
    if not seen[ck] then detailCache[ck] = nil end
  end
  for i, e in ipairs(items) do
    local label = cfg.names[e.key]
    if not label and e.dn and not DEFAULT_NAMES[e.dn] then label = e.dn end
    e.label = cleanLabel(label or ("Kontrapsiyon " .. i))
  end
  return true
end

local function dispenserEmpty()
  local ok, list = pcall(disp.list)
  if not ok or type(list) ~= "table" then return false end
  return next(list) == nil
end

-- ---------------------------------------------------------------------------
-- Monitor

local page = 1
local status, statusCol = "", colors.lightGray
local busy = nil        -- { label, t0 }
local lastKey = nil     -- en son isinlanilan (yalniz bellekte)
local queued = nil      -- siradaki contraption'in anahtari (tek yer; yenisi eskisini siler)
local sending = false   -- aktarim surerken ikinci gonderimi engeller
local flash = nil       -- secilen contraption'in anahtari
local buttons = {}      -- { x1, y1, x2, y2, action }

local statusUntil = nil -- gecici uyarinin bitis zamani
local function setStatus(s, c, temp)
  status, statusCol = s, c or colors.lightGray
  statusUntil = temp and (os.clock() + 3) or nil
end

-- Gecici uyari bitince: son isinlanilan yer ya da "Hazir"
local function restoreStatus()
  if not statusUntil or os.clock() < statusUntil or busy then return end
  statusUntil = nil
  local e = lastKey and byKey[lastKey]
  if e then setStatus("Son: " .. e.label, colors.yellow) else setStatus("Hazir") end
end

-- Kahve/gri tonlar: monitorun paletini degistirir (sadece bu monitorde).
local PALETTE = {
  [colors.black] = 0x1C1814,     -- arka plan
  [colors.gray] = 0x3A332C,      -- baslik, pasif dugme
  [colors.brown] = 0x6E5238,     -- dugme
  [colors.cyan] = 0x5C4632,      -- dugme (ikinci ton)
  [colors.lightGray] = 0xA89C8C, -- soluk yazi
  [colors.white] = 0xEDE4D6,     -- yazi
  [colors.yellow] = 0xF2C94C,    -- son isinlanilan yer
  [colors.orange] = 0xD9822B,    -- secilen / uyari
  [colors.purple] = 0xB08A4A,    -- sirada bekleyen
}

local function setPalette(on)
  for c, v in pairs(PALETTE) do
    if on then mon.setPaletteColour(c, v)
    else mon.setPaletteColour(c, term.nativePaletteColour(c)) end
  end
end

local function pickScale()
  mon.setTextScale(cfg.scale or 0.5)
end

local function center(y, text, fg, bg, x1, x2)
  local w = select(1, mon.getSize())
  x1, x2 = x1 or 1, x2 or w
  if #text > x2 - x1 + 1 then text = text:sub(1, x2 - x1 + 1) end
  mon.setCursorPos(x1 + math.floor((x2 - x1 + 1 - #text) / 2), y)
  if bg then mon.setBackgroundColor(bg) end
  if fg then mon.setTextColor(fg) end
  mon.write(text)
end

local function fill(x1, y1, x2, y2, bg)
  mon.setBackgroundColor(bg)
  local line = string.rep(" ", x2 - x1 + 1)
  for y = y1, y2 do
    mon.setCursorPos(x1, y)
    mon.write(line)
  end
end

-- Uzun isim dugmenin icinde sola dogru kayar. Basta biraz bekler.
local scrollTick = 0
local needScroll = false
local function fitText(text, width)
  if #text <= width then return text end
  needScroll = true
  local s = text .. "   "
  local off = math.max(0, scrollTick % (#s + 6) - 6) % #s
  return (s .. s):sub(off + 1, off + width)
end

local function draw()
  local w, h = mon.getSize()
  buttons = {}
  needScroll = false
  mon.setBackgroundColor(colors.black)
  mon.clear()

  -- baslik
  fill(1, 1, w, 1, colors.gray)
  center(1, cfg.title or "ISINLANMA", colors.yellow, colors.gray)

  -- alt bilgi satiri
  center(h, fitText(status, w - 2), statusCol, colors.black, 2, w - 1)

  -- sabit boyutlu dugme izgarasi: soldan saga, yukaridan asagi
  local cols = cfg.cols or 3
  local gx, gy = 2, 1                -- dugmeler arasi bosluk
  local bw = cfg.btnW or math.max(3, math.floor((w - 4 - (cols - 1) * gx) / cols))
  local bh = cfg.btnH or 3
  local top, bottom = 3, h - 3       -- h-2: sayfa satiri, h: durum
  local rows = math.max(1, math.floor((bottom - top + 1 + gy) / (bh + gy)))
  local perPage = cols * rows
  local pages = math.max(1, math.ceil(#items / perPage))
  if page > pages then page = pages end
  if page < 1 then page = 1 end
  local x0 = math.floor((w - (cols * bw + (cols - 1) * gx)) / 2) + 1

  if #items == 0 then
    center(math.floor(h / 2), "Barrel bos", colors.lightGray, colors.black)
  end

  local first = (page - 1) * perPage + 1
  for i = first, math.min(#items, first + perPage - 1) do
    local e = items[i]
    local k = i - first
    local x1 = x0 + (k % cols) * (bw + gx)
    local y1 = top + math.floor(k / cols) * (bh + gy)
    local x2, y2 = x1 + bw - 1, y1 + bh - 1
    local bg, fg = colors.brown, colors.white
    if lastKey == e.key then fg = colors.yellow end
    if busy then bg, fg = colors.gray, colors.lightGray end
    if not e.present then bg, fg = colors.gray, colors.lightGray end
    if queued == e.key then bg, fg = colors.purple, colors.black end
    if flash == e.key then bg, fg = colors.orange, colors.black end
    fill(x1, y1, x2, y2, bg)
    center(y1 + math.floor((bh - 1) / 2), fitText(e.label, bw - 2), fg, bg, x1 + 1, x2 - 1)
    buttons[#buttons + 1] = { x1, y1, x2, y2, { "go", i } }
  end

  -- sayfa oklari
  if pages > 1 then
    local y = h - 2
    if page > 1 then
      mon.setCursorPos(x0, y); mon.setBackgroundColor(colors.gray); mon.setTextColor(colors.white)
      mon.write(" < ")
      buttons[#buttons + 1] = { x0, y, x0 + 2, y, { "page", -1 } }
    end
    center(y, page .. "/" .. pages, colors.lightGray, colors.black)
    if page < pages then
      local xr = w - x0 - 1
      mon.setCursorPos(xr, y); mon.setBackgroundColor(colors.gray); mon.setTextColor(colors.white)
      mon.write(" > ")
      buttons[#buttons + 1] = { xr, y, xr + 2, y, { "page", 1 } }
    end
  end
  mon.setBackgroundColor(colors.black)
end

-- ---------------------------------------------------------------------------
-- Gonderme

local function send(e)
  if not dispenserEmpty() then
    setStatus("Dispenser dolu, bekle", colors.orange, true)
    return nil, "dispenser dolu"
  end
  local ok, n = pcall(barrel.pushItems, dispName, e.slot, 1)
  if not ok or not n or n < 1 then
    local ok2, n2 = pcall(disp.pullItems, barrelName, e.slot, 1)
    if ok2 and n2 and n2 > 0 then ok, n = true, n2
    else
      setStatus("Aktarilamadi! Kablolu modem?", colors.red, true)
      return nil, "aktarilamadi"
    end
  end
  if cfg.redstone then
    redstone.setOutput(cfg.redstone, true)
    sleep(0.2)
    redstone.setOutput(cfg.redstone, false)
  end
  busy = { label = e.label, t0 = os.clock() }
  lastKey = e.key
  flash = e.key
  setStatus("Isinlaniyor: " .. e.label, colors.orange)
  return true
end

-- Monitor ve uzaktan gelen secimler sadece sirayi (queued) degistirir. Gondermeyi tryQueue yapar.

-- Siradaki neden bekliyor? nil: simdi gonderilebilir
local function waitReason()
  if busy or sending then return "isinlanma suruyor" end
  for _, e in ipairs(items) do
    if not e.present then return e.label .. " donmedi" end
  end
  return nil
end

local function tryQueue()
  if not queued or sending then return end
  local e = byKey[queued]
  if not e then queued = nil; return end
  if waitReason() then return end
  sending = true
  local key = queued
  queued = nil
  local ok, r1, r2 = pcall(send, e)
  sending = false
  if ok and r1 then return end
  local err = ok and r2 or tostring(r1)
  -- dispenser hala doluysa sirada kalsin (bu arada yeni secim geldiyse o kalir)
  if err == "dispenser dolu" and queued == nil then queued = key end
end

local function request(e)
  if not e then return nil, "boyle bir yer yok" end
  queued = e.key
  setStatus("Sirada: " .. e.label, colors.orange)
  tryQueue()
  return true, queued ~= nil
end

-- Sira varsa alt satirda "Sirada: X (neden)" yazar; gecici uyarilar once gosterilir.
local function queueStatus()
  if not queued or statusUntil then return end
  local e = byKey[queued]
  if not e then return end
  local why = waitReason()
  setStatus("Sirada: " .. e.label .. (why and (" (" .. why .. ")") or ""), colors.orange)
end

local function cancelQueue()
  queued = nil
  setStatus("Sira iptal", colors.lightGray, true)
end

local function updateBusy()
  if not busy then return end
  local gone = dispenserEmpty()
  if gone and os.clock() - busy.t0 > 1 then
    setStatus("Son: " .. busy.label, colors.yellow)
    busy, flash = nil, nil
  elseif os.clock() - busy.t0 > (cfg.wait or 15) then
    setStatus("Dispenser bosalmadi!", colors.orange)
    busy, flash = nil, nil
  end
end

-- ---------------------------------------------------------------------------
-- Dongu

local function printList()
  print("Barreldaki contraption'lar:")
  for i, e in ipairs(items) do
    print(("%2d) %s"):format(i, e.label))
  end
end

-- ---------------------------------------------------------------------------
-- Uzaktan kontrol

local PROTO = "teleport"
local watchers = {}     -- [bilgisayar id] = son "list" istegi zamani
local lastSig = nil     -- durum degisti mi diye karsilastirmak icin

local function stateMsg()
  local list = {}
  for i, e in ipairs(items) do
    list[i] = { i = i, key = e.key, name = e.label, here = e.present, ready = e.present and not waitReason() }
  end
  local le = lastKey and byKey[lastKey]
  local qe = queued and byKey[queued]
  return {
    t = "list", name = cfg.title or "ISINLANMA",
    busy = busy and busy.label or nil, last = le and le.label or nil, items = list,
    queued = qe and qe.label or nil, waiting = qe and waitReason() or nil,
  }
end

local function stateSig()
  local parts = { busy and busy.label or "-", lastKey or "-", queued or "-" }
  for _, e in ipairs(items) do parts[#parts + 1] = e.key .. (e.present and "+" or "-") .. e.label end
  return table.concat(parts, "|")
end

local function notify()
  local sig = stateSig()
  if sig == lastSig then return end
  lastSig = sig
  if not rednet.isOpen() then return end
  local msg
  for id, t in pairs(watchers) do
    if os.clock() - t > 30 then watchers[id] = nil
    else
      msg = msg or stateMsg()
      rednet.send(id, msg, PROTO)
    end
  end
end

local function allowed(id)
  if not cfg.allow then return true end
  for _, a in ipairs(cfg.allow) do if a == id then return true end end
  return false
end

local function findItem(m)
  if m.key and byKey[m.key] then return byKey[m.key] end
  if tonumber(m.i) then return items[tonumber(m.i)] end
  if type(m.name) == "string" then
    for _, e in ipairs(items) do
      if e.label:lower() == m.name:lower() then return e end
    end
  end
end

local function openModems()
  local any = false
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "modem") then
      if not rednet.isOpen(name) then rednet.open(name) end
      any = true
    end
  end
  return any
end

local function netLoop()
  while true do
    local id, m = rednet.receive(PROTO)
    if type(m) == "table" and allowed(id) then
      if m.t == "find" then
        rednet.send(id, { t = "here", name = cfg.title or "ISINLANMA" }, PROTO)
      elseif m.t == "list" then
        watchers[id] = os.clock()
        scan()
        rednet.send(id, stateMsg(), PROTO)
      elseif m.t == "go" then
        watchers[id] = os.clock()
        scan()
        local e = findItem(m)
        local ok, q = request(e)
        rednet.send(id, { t = "go", ok = ok == true, queued = ok and q or false, name = e and e.label,
          err = (not ok) and q or nil }, PROTO)
        os.queueEvent("teleport_redraw")
      elseif m.t == "cancel" then
        watchers[id] = os.clock()
        cancelQueue()
        rednet.send(id, { t = "cancel", ok = true }, PROTO)
        os.queueEvent("teleport_redraw")
      end
    end
  end
end

local function monitorLoop()
  local timer = os.startTimer(0)
  local anim = os.startTimer(0.3)
  while true do
    local ev, a, b, c = os.pullEvent()
    if ev == "timer" and a == timer then
      scan()
      updateBusy()
      tryQueue()
      restoreStatus()
      queueStatus()
      draw()
      notify()
      timer = os.startTimer((busy or queued) and 0.5 or 2)
    elseif ev == "timer" and a == anim then
      scrollTick = scrollTick + 1
      if needScroll then draw() end
      anim = os.startTimer(0.3)
    elseif ev == "monitor_touch" and a == monName then
      for _, bt in ipairs(buttons) do
        if b >= bt[1] and b <= bt[3] and c >= bt[2] and c <= bt[4] then
          local act = bt[5]
          if act[1] == "page" then
            page = page + act[2]
          elseif act[1] == "go" then
            request(items[act[2]])
            queueStatus()
          end
          break
        end
      end
      draw()
      notify()
    elseif ev == "teleport_redraw" then
      draw()
      notify()
    elseif ev == "monitor_resize" or ev == "peripheral" or ev == "peripheral_detach" then
      if ev == "peripheral" then openModems() end
      pickScale()
      draw()
    end
  end
end

local function termLoop()
  term.clear()
  term.setCursorPos(1, 1)
  print("Isinlanma secici calisiyor.")
  print("Barrel: " .. barrelName .. "  Dispenser: " .. dispName)
  print("Komutlar: ad <no> <isim> | sil <no> | liste | iptal | cik")
  if openModems() then
    print("Uzaktan kontrol acik. Bu bilgisayarin ID'si: " .. os.getComputerID())
  else
    print("Modem yok: uzaktan kontrol kapali.")
  end
  scan()
  printList()
  while true do
    write("> ")
    local line = read()
    local cmd, rest = line:match("^%s*(%S+)%s*(.-)%s*$")
    if cmd == "cik" then return
    elseif cmd == "liste" then scan(); printList()
    elseif cmd == "iptal" then cancelQueue(); draw(); print("Sira bos.")
    elseif cmd == "ad" then
      local no, name = rest:match("^(%d+)%s+(.+)$")
      local e = no and items[tonumber(no)]
      if e then
        cfg.names[e.key] = name
        saveCfg(); scan(); draw()
        print("Kaydedildi: " .. no .. " = " .. name)
      else print("Kullanim: ad <no> <isim>") end
    elseif cmd == "sil" then
      local e = items[tonumber(rest) or -1]
      if e then
        cfg.names[e.key] = nil
        saveCfg(); scan(); draw()
        print("Silindi.")
      else print("Kullanim: sil <no>") end
    elseif cmd then
      print("Bilinmeyen komut")
    end
  end
end

pickScale()
setPalette(true)
setStatus("Hazir")
parallel.waitForAny(monitorLoop, termLoop, netLoop)
setPalette(false)
mon.setBackgroundColor(colors.black)
mon.clear()
