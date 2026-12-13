-- CepOS cekirdegi
--
-- Uc katman:
--   servisler  (services/*.lua): arka planda hep calisir, veri ve baglanti tutar, API sunar.
--                                Ornek: OS.svc.gps.pos(), OS.svc.target.set(...), OS.svc.hive.status()
--   uygulamalar (apps/*.lua)   : ekran. Servisleri kullanir, kendi verisini tutmaz.
--   cekirdek (bu dosya)        : olay dongusu, servis/uygulama yasam dongusu, zamanlayicilar,
--                                olay yolu (OS.on / OS.emit), bildirim, ust cubuk, hata yalitimi.
--
-- Bir servis ya da uygulama hata verirse sistem cokmez: hata kaydedilir (SISTEM > KAYIT ve
-- /cepos/hata.log), uygulama kapanir, servis "HATA" durumuna duser ve yeniden baslatilabilir.
local ROOT = ...
local OS = { version = "1.0", root = ROOT, running = true }
local ENV = setmetatable({ OS = OS }, { __index = _ENV })

-- Bir dosyayi CepOS ortaminda (OS, U, UI hazir) calistirir
function OS.loadRel(rel, ...)
  local path = fs.combine(ROOT, rel)
  local f = fs.open(path, "r")
  if not f then error(rel .. " bulunamadi", 0) end
  local src = f.readAll()
  f.close()
  local fn, err = load(src, "@" .. rel, "t", ENV)
  if not fn then error(err, 0) end
  return fn(...)
end

local U = OS.loadRel("lib/util.lua")
ENV.U = U
local UI = OS.loadRel("lib/ui.lua", U)
ENV.UI = UI

local SERVICE_LIST = { "net", "clock", "gps", "hive", "mapdata", "waypoints", "drone", "target", "storage", "teleport" }
local APP_LIST = { "home", "harita", "pusula", "konumlar", "madenci", "depo", "drone", "sistem", "hedef", "teleport" }
local TICK = 0.5
local LOG_FILE = fs.combine(ROOT, "hata.log")

---------------------------------------------------------------- kayit
OS.logs = {}
function OS.log(msg, isErr)
  msg = tostring(msg)
  OS.logs[#OS.logs + 1] = { t = U.now(), msg = msg, err = isErr }
  while #OS.logs > 60 do table.remove(OS.logs, 1) end
  if isErr then
    pcall(function()
      if fs.exists(LOG_FILE) and fs.getSize(LOG_FILE) > 8192 then fs.delete(LOG_FILE) end
      local f = fs.open(LOG_FILE, "a")
      if f then f.writeLine(("[gun %d %s] %s"):format(os.day(), textutils.formatTime(os.time(), true), msg)); f.close() end
    end)
  end
end

---------------------------------------------------------------- olay yolu
local subs = {}
function OS.on(topic, fn)
  subs[topic] = subs[topic] or {}
  table.insert(subs[topic], fn)
end
function OS.emit(topic, ...)
  for _, fn in ipairs(subs[topic] or {}) do
    local ok, err = pcall(fn, ...)
    if not ok then OS.log("olay " .. topic .. ": " .. tostring(err), true) end
  end
end

---------------------------------------------------------------- zamanlayici / cizim istegi
local timers = {}
function OS.after(sec, fn)
  local id = os.startTimer(sec)
  timers[id] = fn
  return id
end
function OS.cancel(id)
  if not id then return end
  timers[id] = nil
  if os.cancelTimer then pcall(os.cancelTimer, id) end
end

local dirty = true
function OS.redraw() dirty = true end

-- Ust cubukta kisa bildirim
local toast
function OS.notify(text, col, secs)
  toast = { text = tostring(text), col = col or colors.lightBlue, till = U.now() + (secs or 4) }
  dirty = true
end

---------------------------------------------------------------- servisler
OS.svc = {}        -- ad -> servis (API)
OS.services = {}   -- sirali: { name, def, co, filter, err }

local function svcErr(s, err)
  s.err = tostring(err)
  OS.log("servis " .. s.name .. ": " .. s.err, true)
end

local function resumeSvc(s, ev)
  local ok, filter
  if ev then ok, filter = coroutine.resume(s.co, table.unpack(ev, 1, ev.n))
  else ok, filter = coroutine.resume(s.co) end
  if not ok then svcErr(s, filter); s.co = nil
  elseif coroutine.status(s.co) == "dead" then s.co = nil
  else s.filter = filter end
end

local function startService(s)
  s.err = nil
  if s.def.start then
    local ok, err = pcall(s.def.start)
    if not ok then svcErr(s, err); return end
  end
  if s.def.loop then
    s.co = coroutine.create(s.def.loop)
    s.filter = nil
    resumeSvc(s)
  end
end

function OS.restartService(name)
  for _, s in ipairs(OS.services) do
    if s.name == name then
      if s.def.stop then pcall(s.def.stop) end
      s.co = nil
      startService(s)
      OS.log("servis yeniden basladi: " .. name)
      return true
    end
  end
end

-- Servis durumu: metin, renk
function OS.serviceStatus(s)
  if s.err then return "HATA", colors.red end
  if s.def.loop and not s.co then return "DURDU", colors.orange end
  if s.def.status then
    local ok, t, c = pcall(s.def.status)
    if ok and t then return t, c or colors.lime end
  end
  return "calisiyor", colors.lime
end

---------------------------------------------------------------- uygulamalar
OS.apps = {}       -- id -> tanim
OS.appOrder = {}   -- ana ekrandaki sira
OS.stack = {}      -- { def, inst, cb }

local function top() return OS.stack[#OS.stack] end
function OS.fg() local e = top(); return e and e.def.id end
function OS.fgDef() local e = top(); return e and e.def end

local function appCrash(e, err)
  OS.log(e.def.id .. ": " .. tostring(err), true)
  if e.def.id == "home" then e.broken = tostring(err); return end
  OS.notify(e.def.name .. " hata verdi", colors.red, 6)
  for i = #OS.stack, 2, -1 do
    if OS.stack[i] == e then table.remove(OS.stack, i) end
  end
  dirty = true
end

-- Uygulama fonksiyonunu korumali cagir
local function call(e, fname, ...)
  local f = e.inst[fname]
  if not f then return true end
  local res = table.pack(pcall(f, ...))
  if not res[1] then appCrash(e, res[2]) end
  return table.unpack(res, 1, res.n)
end

-- Uygulama ac. def.single olanlar yiginda zaten varsa ona donulur (inst.reopen(args)).
-- onResult: uygulama OS.finish(sonuc) ile kapaninca cagrilir (geri tusunda sonuc nil).
function OS.open(id, args, onResult)
  local def = OS.apps[id]
  if not def then OS.notify("Uygulama yok: " .. tostring(id), colors.red); return end
  args = args or {}
  if def.single then
    for i = #OS.stack, 1, -1 do
      local e = OS.stack[i]
      if e.def == def then
        while #OS.stack > i do OS.close(nil, true) end
        e.cb = onResult
        call(e, "reopen", args)
        UI.cur, dirty = nil, true
        return
      end
    end
  end
  local ok, inst = pcall(def.new, args)
  if ok and type(inst) ~= "table" then ok, inst = false, "new() tablo dondurmedi" end
  if not ok then
    OS.log(id .. ": " .. tostring(inst), true)
    OS.notify(def.name .. " acilamadi", colors.red, 6)
    return
  end
  if top() then call(top(), "pause") end
  OS.stack[#OS.stack + 1] = { def = def, inst = inst or {}, cb = onResult }
  while #OS.stack > 10 do table.remove(OS.stack, 2) end
  UI.cur, dirty = nil, true
end

-- En ustteki uygulamayi kapat (ana ekran kapanmaz)
function OS.close(result, quiet)
  if #OS.stack <= 1 then return end
  local e = table.remove(OS.stack)
  call(e, "close")
  UI.cur, dirty = nil, true
  if e.cb then
    local ok, err = pcall(e.cb, result)
    if not ok then OS.log("sonuc " .. e.def.id .. ": " .. tostring(err), true) end
  end
  if not quiet and top() then call(top(), "resume") end
end
OS.finish = OS.close

-- Geri: once uygulamanin ic ekrani, sonra uygulama kapanir
function OS.back()
  local e = top()
  if e.inst.back then
    local ok, handled = call(e, "back")
    if ok and handled then dirty = true; return end
  end
  OS.close()
end

function OS.home() while #OS.stack > 1 do OS.close(nil, true) end; call(top(), "resume") end

function OS.quit() OS.running = false end

-- Uygulama yigininda mi (ustte olmasa da)
function OS.isOpen(id)
  for _, e in ipairs(OS.stack) do if e.def.id == id then return true end end
  return false
end

---------------------------------------------------------------- cizim
local function drawHeader(e)
  local W = UI.W
  UI.fillLine(1, colors.gray)
  local x = 1
  if #OS.stack > 1 then x = UI.btn(1, 1, "<", colors.lightGray, colors.black, OS.back) + 1 end
  if toast and U.now() < toast.till then
    UI.text(x, 1, U.padr(" " .. toast.text, W - x + 1), UI.ink(toast.col), toast.col)
    UI.area(x, 1, W, 1, function() toast = nil end)
    return
  end
  toast = nil
  local title, right, rcol = e.def.name, nil, nil
  if e.inst.title then
    local ok, t, r, c = pcall(e.inst.title)
    if ok then title, right, rcol = t or title, r, c end
  end
  local clock = OS.svc.clock and OS.svc.clock.text() or ""
  local limit = W - #clock - 1          -- basligin kullanabilecegi son sutun
  UI.text(W - #clock + 1, 1, clock, colors.white, colors.gray)
  if right and right ~= "" then
    UI.text(limit - #right + 1, 1, right, rcol or colors.lightGray, colors.gray)
    limit = limit - #right - 1
  end
  UI.text(x, 1, U.fit(title, limit - x), colors.yellow, colors.gray)
end

local function draw()
  dirty = false
  UI.reset()
  local e = top()
  drawHeader(e)
  if e.broken then
    UI.text(1, 3, "Ana ekran hata verdi:", colors.red)
    for i, l in ipairs(U.wrap(e.broken, UI.W)) do UI.text(1, 3 + i, l, colors.lightGray) end
    UI.btn(1, UI.H, " KABUGA DON ", colors.lightGray, colors.black, OS.quit)
    return
  end
  call(e, "draw")
  if top() ~= e then return draw() end  -- cizimde coktuyse alttakini ciz
  UI.finish()
end

---------------------------------------------------------------- girdi
local dragY
local function input(ev)
  local e = top()
  local name = ev[1]
  if e.inst.event then
    local ok, handled = call(e, "event", ev)
    if not ok or handled then return end
  end
  if name == "mouse_click" then
    UI.cur = nil
    dragY = ev[4]
    local b = UI.hit(ev[3], ev[4])
    if b and b.fn then
      local ok, err = pcall(b.fn)
      if not ok then appCrash(top(), err) end
    end
  elseif name == "mouse_drag" then
    if dragY and ev[4] ~= dragY then UI.scrollBy(dragY - ev[4]); dragY = ev[4] end
  elseif name == "mouse_up" then
    dragY = nil
  elseif name == "mouse_scroll" then
    UI.scrollBy(ev[2])
  elseif name == "key" then
    if not UI.listKey(ev[2]) and ev[2] == keys.backspace then OS.back() end
  end
end

local INPUT = { mouse_click = true, mouse_drag = true, mouse_up = true, mouse_scroll = true,
  key = true, key_up = true, char = true, paste = true }

---------------------------------------------------------------- yukleme / calistirma
for _, name in ipairs(SERVICE_LIST) do
  local ok, def = pcall(OS.loadRel, "services/" .. name .. ".lua")
  local s = { name = name, def = ok and def or {} }
  if not ok then s.err = tostring(def); OS.log("servis yuklenemedi " .. name .. ": " .. s.err, true) end
  OS.services[#OS.services + 1] = s
  OS.svc[name] = s.def
end

for _, id in ipairs(APP_LIST) do
  local ok, def = pcall(OS.loadRel, "apps/" .. id .. ".lua")
  if ok and type(def) == "table" then
    def.id = id
    def.name = def.name or id:upper()
    OS.apps[id] = def
    if not def.hidden then OS.appOrder[#OS.appOrder + 1] = def end
  else
    OS.log("uygulama yuklenemedi " .. id .. ": " .. tostring(def), true)
  end
end

function OS.run()
  for _, s in ipairs(OS.services) do if not s.err then startService(s) end end
  OS.stack = {}
  OS.open("home")
  local tickId = os.startTimer(0)
  while OS.running do
    if dirty then draw() end
    local ev = table.pack(os.pullEventRaw())
    local name = ev[1]
    if name == "terminate" then break end
    for _, s in ipairs(OS.services) do
      if s.co and (s.filter == nil or s.filter == name) then resumeSvc(s, ev) end
    end
    if name == "timer" and ev[2] == tickId then
      tickId = os.startTimer(TICK)
      local t = U.now()
      for _, s in ipairs(OS.services) do
        if s.def.tick and not s.err then
          local ok, err = pcall(s.def.tick, t)
          if not ok then svcErr(s, err) end
        end
      end
      dirty = true
    elseif name == "timer" and timers[ev[2]] then
      local fn = timers[ev[2]]
      timers[ev[2]] = nil
      local ok, err = pcall(fn)
      if not ok then OS.log("zamanlayici: " .. tostring(err), true) end
    else
      for _, s in ipairs(OS.services) do
        if s.def.event and not s.err then
          local ok, err = pcall(s.def.event, ev)
          if not ok then svcErr(s, err) end
        end
      end
      if INPUT[name] then input(ev); dirty = true
      elseif name == "term_resize" then UI.resize(); dirty = true end
    end
  end
  for _, s in ipairs(OS.services) do if s.def.stop then pcall(s.def.stop) end end
end

return OS
