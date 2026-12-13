-- Isinlanma baglantisi (teleport/teleport.lua ile ayni "teleport" protokolu):
--   {t="find"} (broadcast)  -> {t="here", name}
--   {t="list"}              -> {t="list", name, busy, last, queued, waiting,
--                                items={ {i, key, name, here, ready}, ... }}
--   {t="go", key=..}        -> {t="go", ok, queued, name, err}  (queued: siraya kondu)
--   {t="cancel"}            -> {t="cancel", ok}  (siradaki secimi iptal eder)
--   Bilgisayar tek bir sira tutar: yeni secim eskisinin yerine gecer, kartlar donunce gider.
--   Isinlanma bilgisayari son 30 sn'de istek gonderenlere durum degisince kendiliginden "list" yollar.
--   Bu yuzden uygulama acikken 10 sn'de bir "list" sorulur (abonelik tazelenir).
-- API:
--   teleport.cfg (secili cihaz: cfg.id, cfg.name), teleport.state (son "list"), teleport.live()
--   teleport.found[id] = ad, teleport.find(), teleport.pick(id, ad), teleport.refresh()
--   teleport.go(yer), teleport.cancel(), teleport.pending (cevap beklenen yerin adi)
local PROTO = "teleport"
local CFG = "/teleport_cep.cfg"
local ASK_EVERY = 10

local T = {
  title = "Isinlanma", cfg = {}, found = {}, findAt = 0,
  state = nil, stateAt = 0, askAt = 0, pending = nil, pendingAt = 0,
}

local function now() return U.now() end
local function save() U.writeTable(CFG, T.cfg) end

function T.live() return T.state ~= nil and now() - T.stateAt < 3 * ASK_EVERY end

function T.find()
  T.found, T.findAt = {}, now()
  OS.svc.net.broadcast({ t = "find" }, PROTO)
end

function T.refresh()
  if not T.cfg.id then T.find(); return end
  T.askAt = now()
  OS.svc.net.send(T.cfg.id, { t = "list" }, PROTO)
end

function T.pick(id, name)
  if T.cfg.id ~= id then T.state, T.stateAt = nil, 0 end
  T.cfg.id, T.cfg.name = id, name
  save()
  T.refresh()
end

function T.go(item)
  if not T.cfg.id or not item then return false end
  T.pending, T.pendingAt = item.name, now()
  return OS.svc.net.send(T.cfg.id, { t = "go", key = item.key, name = item.name }, PROTO)
end

function T.cancel()
  if not T.cfg.id then return false end
  return OS.svc.net.send(T.cfg.id, { t = "cancel" }, PROTO)
end

function T.start()
  T.cfg = U.readTable(CFG) or {}
  OS.svc.net.on(PROTO, function(id, m)
    if type(m) ~= "table" then return false end
    if m.t == "here" then
      T.found[id] = U.fit(tostring(m.name or ("#" .. id)), 20)
      if not T.cfg.id then T.pick(id, T.found[id]) end
      return OS.fg() == "teleport"
    end
    if id ~= T.cfg.id then return false end
    if m.t == "list" and type(m.items) == "table" then
      T.state, T.stateAt = m, now()
      if type(m.name) == "string" and m.name ~= T.cfg.name then T.cfg.name = m.name; save() end
      return OS.fg() == "teleport" or OS.fg() == "home"
    elseif m.t == "go" then
      T.pending = nil
      if m.ok and m.queued then OS.notify("Sirada: " .. tostring(m.name or "?"), colors.orange)
      elseif m.ok then OS.notify("Isinlaniyor: " .. tostring(m.name or "?"), colors.lime)
      else OS.notify("Olmadi: " .. tostring(m.err or "?"), colors.red) end
      return true
    elseif m.t == "cancel" then
      OS.notify("Sira iptal", colors.lightGray)
      T.refresh()
      return true
    end
    return false
  end)
end

function T.tick(t)
  if T.pending and t - T.pendingAt > 3 then
    T.pending = nil
    OS.notify("Cevap gelmedi", colors.orange)
  end
  if OS.fg() == "teleport" and T.cfg.id and t - T.askAt > (T.state and ASK_EVERY or 3) then
    T.refresh()
  end
end

function T.status()
  if not T.cfg.id then return "cihaz secilmedi", colors.lightGray end
  if T.live() then return "bagli", colors.lime end
  return "cevap yok", colors.orange
end

return T
