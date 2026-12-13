-- ISINLANMA: teleport/teleport.lua bilgisayarindaki yerleri listeler, dokununca isinlar.
-- Her yere dokunulabilir: bilgisayar secimi siraya koyar (tek sira, son dokunulan kalir) ve
-- butun kartlar barrela donunce gonderir. Barrelda olmayan yer gri, sirada olan turuncu,
-- son isinlanilan yer sari.
-- Klavye: r yenile.
local A = { name = "ISINLANMA", color = colors.brown, single = true }

function A.summary()
  local T = OS.svc.teleport
  if not T.cfg.id then return "cihaz secilmedi", colors.lightGray end
  local s = T.state
  if not s or not T.live() then return "cevap yok", colors.orange end
  if s.queued then return "Sirada: " .. s.queued, colors.orange end
  if s.busy then return "Isinlaniyor: " .. s.busy, colors.orange end
  if s.last then return "Son: " .. s.last, colors.yellow end
  return #s.items .. " yer", colors.lightGray
end

function A.new()
  local T = OS.svc.teleport
  local screen = T.cfg.id and "main" or "find"
  local autoPick = T.cfg.id == nil   -- ilk bulunan cihaz secilince listeye gec
  if screen == "find" then T.find() else T.refresh() end
  local self = {}

  -- Sigmayan isim saniyede iki harf sola kayar (ekran 0.5 sn'de bir yenilenir)
  local function scrollText(text, w)
    if #text <= w then return text end
    local t = text .. "   "
    local off = math.max(0, math.floor(U.now() * 2) % (#t + 4) - 4)
    return (t .. t):sub(off + 1, off + w)
  end

  local function openFind() screen = "find"; autoPick = false; T.find() end

  local function drawMain()
    local W = UI.W
    local L = UI.list("teleport")
    local s = T.state
    if not s then
      if U.now() - T.askAt < 3 then L:row({ UI.T(" Soruluyor...", colors.yellow) })
      else
        L:para("Cevap yok. Isinlanma bilgisayari acik, modemi takili ve menzilde mi?", colors.red, nil, 1)
      end
    else
      if T.pending then L:row({ UI.T(U.fit(" Gonderiliyor: " .. T.pending, W), colors.yellow) })
      elseif s.queued then
        L:row({ UI.T(U.fit(" Sirada: " .. s.queued, W), colors.orange) })
        if s.waiting then L:row({ UI.T(U.fit(" (" .. s.waiting .. ")", W), colors.lightGray) }) end
      elseif s.busy then L:row({ UI.T(U.fit(" Isinlaniyor: " .. s.busy, W), colors.orange) })
      elseif s.last then L:row({ UI.T(U.fit(" Son: " .. s.last, W), colors.yellow) })
      else L:row({ UI.T(" Bir yer sec", colors.lightGray) }) end
      L:blank()
      if #s.items == 0 then L:para("Barrelda contraption yok.", colors.lightGray, nil, 1) end
      for _, it in ipairs(s.items) do
        local name = tostring(it.name)
        local here = it.here ~= false
        local bg = here and colors.brown or colors.gray
        local fg = here and colors.white or colors.lightGray
        if s.last == name then fg = colors.yellow end
        if s.queued == name then bg, fg = colors.orange, colors.black end
        local fn = function() T.go(it); OS.redraw() end
        L:row({ UI.T(U.padr(" " .. scrollText(name, W - 2), W), fg, bg) }, fn, bg)
        L:blank()
      end
    end
    if s and s.queued then L:button("SIRAYI IPTAL ET", colors.red, T.cancel) end
    L:button("YENILE (R)", colors.lightGray, T.refresh)
    L:button("CIHAZ DEGISTIR", colors.lightGray, openFind)
    L:draw(2, UI.H)
  end

  local function drawFind()
    local L = UI.list("teleport_find")
    L:header("Isinlanma bilgisayarlari")
    local ids = {}
    for id in pairs(T.found) do ids[#ids + 1] = id end
    table.sort(ids)
    if #ids == 0 then
      if U.now() - T.findAt < 3 then L:row({ UI.T(" Araniyor...", colors.yellow) })
      else L:para("Bulunamadi. Bilgisayarda teleport.lua calisiyor ve kablosuz modem takili mi?", colors.red, nil, 1) end
    end
    for _, id in ipairs(ids) do
      local sel = id == T.cfg.id
      L:button((sel and "> " or "") .. T.found[id] .. " #" .. id, sel and colors.yellow or colors.brown, function()
        T.pick(id, T.found[id]); screen = "main"
      end)
    end
    L:blank()
    L:button("TEKRAR ARA", colors.lightGray, T.find)
    L:draw(2, UI.H)
  end

  function self.reopen() T.refresh() end

  function self.title()
    if screen == "find" then return "ISINLANMA: SEC" end
    local live = T.live()
    return U.fit(tostring(T.cfg.name or "ISINLANMA"), 12), live and "BAGLI" or "YOK",
      live and colors.lime or colors.red
  end

  function self.draw()
    if screen == "find" and autoPick and T.cfg.id then screen, autoPick = "main", false end
    if screen == "find" then drawFind() else drawMain() end
  end

  function self.back()
    if screen == "find" and T.cfg.id then screen = "main"; return true end
    return false
  end

  function self.event(ev)
    if ev[1] == "char" and ev[2] == "r" then
      if screen == "find" then T.find() else T.refresh() end
      return true
    end
    return false
  end

  return self
end

return A
