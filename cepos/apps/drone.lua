-- DRONE: kargo dronu kumandasi (drone servisi). Sade panel: CAGIR (konumuma / pesime), EVE GONDER,
-- KALK/IN, ACIL; "..." altinda elle kumanda ve ayarlar. Kisayollar dugmelerde yazar ve sadece o an
-- ekranda gorunen dugmeler icin calisir. Uygulama acikken kumanda akisi (drone.stream) aciktir:
-- drone sadece son 5 sn'de komut alan kumandaya telemetri yollar.
local A = { name = "DRONE", color = colors.orange, single = true, gpsFast = true }

local AXES = {
  w = { "fwd", 1 }, s = { "fwd", -1 }, d = { "side", 1 }, a = { "side", -1 },
  e = { "yaw", 1 }, q = { "yaw", -1 }, space = { "up", 1 }, leftShift = { "up", -1 }, rightShift = { "up", -1 },
  z = { "winch", 1 }, x = { "winch", -1 },
}
local MAIN_ACTS = { c = "call", p = "follow", h = "home", t = "arm", k = "kill", m = "more" }
local MORE_ACTS = { g = "auto", j = "sethome", l = "log", r = "pick" }
local KEYAX, KMAIN, KMORE = {}, {}, {}
for n, v in pairs(AXES) do if keys[n] then KEYAX[keys[n]] = v end end
for n, v in pairs(MAIN_ACTS) do if keys[n] then KMAIN[keys[n]] = v end end
for n, v in pairs(MORE_ACTS) do if keys[n] then KMORE[keys[n]] = v end end
local MODES = { manuel = "MANUEL", auto = "OTOPILOT", land = "INIYOR", travel = "YOLDA" }
local GOALS = { call = "SANA GELIYOR", home = "EVE GIDIYOR", follow = "TAKIPTE" }

function A.summary()
  local D = OS.svc.drone
  if not D.cfg.drone then return "drone sec", colors.black end
  local s = tostring(D.cfg.name or "drone") .. " #" .. D.cfg.drone
  local rt = U.route(OS.svc.gps.me, D.pos)
  if D.following() then return "TAKIPTE" .. (rt and (" " .. rt.dist .. " blok") or ""), colors.black end
  if rt then s = s .. " " .. rt.dist .. " blok " .. U.SECTOR_S[U.sectorOf(rt.ang) + 1] end
  return s, colors.black
end

function A.new()
  local D = OS.svc.drone
  local self = {}
  local screen = D.cfg.drone and "main" or "find"   -- main | more | find
  local held, touchKey = {}, nil

  local function pushAxes()
    local a = {}
    for k in pairs(held) do
      local m = KEYAX[k]
      if m then a[m[1]] = (a[m[1]] or 0) + m[2] end
    end
    D.setAxes(a)
  end
  local function press(k) if KEYAX[k] and not held[k] then held[k] = true; pushAxes() end end
  local function release(k) if held[k] then held[k] = nil; pushAxes() end end
  local function releaseAll() touchKey = nil; if next(held) then held = {}; pushAxes() end end

  local function act(a)
    if a == "more" then screen = "more"; return end
    if a == "pick" then screen = "find"; D.find(); return end
    D.act(a)
  end

  if screen == "find" then D.find() end
  D.stream(true)
  function self.pause() releaseAll(); D.stream(false) end
  function self.resume() D.stream(true) end
  self.reopen = self.resume
  function self.close() releaseAll(); D.stream(false) end

  ---------------------------------------------------------------- cizim yardimcilari
  -- Basili tutulan tus (2 satir): ustte etiket, altta klavye tusu
  local function holdBtn(x, y, w, label, keyName, hint)
    local k = keys[keyName]
    local on = k and held[k]
    local bg = on and colors.yellow or colors.lightGray
    UI.text(x, y, U.center(label, w), colors.black, bg)
    UI.text(x, y + 1, U.center(hint, w), on and colors.black or colors.gray, bg)
    if k then UI.area(x, y, x + w - 1, y + 1, nil, { hold = k }) end
  end

  local function status(y)
    local tel = D.tel
    local W = UI.W
    if not D.live() then
      UI.text(1, y, U.fit(tel and (" Baglanti koptu (" .. U.dur(U.now() - D.telAt) .. ")") or " Drone'a baglaniliyor...", W),
        tel and colors.red or colors.yellow)
      return
    end
    local x = 1
    local st = tel.armed and " HAVADA " or " YERDE "
    UI.text(x, y, st, colors.black, tel.armed and colors.lime or colors.lightGray); x = x + #st + 1
    local md = MODES[tel.mode] or tostring(tel.mode or "?")
    if tel.mode == "travel" then md = GOALS[tel.goal or ""] or md end
    if tel.mode ~= "manuel" or tel.armed then UI.text(x, y, U.fit(md, W - x + 1), colors.white) end
  end

  -- Uzaklik kutusu: 2 satir + renk
  local function distText()
    if not D.pos then return "DRONE KONUMU YOK", "baglaninca gorunur", colors.lightGray end
    local rt = U.route(OS.svc.gps.me, D.pos)
    if not rt then return "SENIN KONUMUN YOK", "GPS menzilinde ol", colors.lightGray end
    local d = math.floor(math.sqrt(rt.dx * rt.dx + rt.dz * rt.dz + rt.dy * rt.dy) + 0.5)
    local l1 = d <= 2 and "YANINDA" or (d .. " BLOK UZAKTA")
    local parts = {}
    if rt.dist > 1 then parts[#parts + 1] = U.SECTOR[U.sectorOf(rt.ang) + 1] end
    if rt.dy ~= 0 then parts[#parts + 1] = math.abs(rt.dy) .. (rt.dy > 0 and " yukarida" or " asagida") end
    local l2 = table.concat(parts, ", ")
    if not D.live() and D.posAt > 0 then l2 = "son gorulme " .. U.dur(U.now() - D.posAt) .. " once" end
    return l1, l2, D.live() and colors.white or colors.lightGray
  end

  ---------------------------------------------------------------- ekranlar
  local function drawMain()
    local W, H = UI.W, UI.H
    status(2)
    local l1, l2, col = distText()
    UI.fillLine(3, col); UI.fillLine(4, col)
    UI.text(1, 3, U.center(l1, W), colors.black, col)
    UI.text(1, 4, U.center(l2, W), colors.black, col)
    if D.pos and OS.svc.gps.me then
      UI.area(1, 3, W, 4, function() OS.open("pusula", { target = { kind = "drone" } }) end)
    end
    local m, mc = D.message()
    if m then UI.text(1, 5, "> " .. U.fit(m, W - 2), mc) end
    UI.titleBar(7, "CAGIR")
    UI.bigBtn(1, 8, 13, 3, "KONUMUMA", "(C)", colors.cyan, nil, function() act("call") end)
    local fol = D.following()
    UI.bigBtn(15, 8, 12, 3, fol and "TAKIPTE" or "PESIME", "(P)", fol and colors.yellow or colors.cyan, nil,
      function() act("follow") end)
    UI.bigBtn(1, 12, W, 3, "EVE GONDER", "(H)", colors.orange, nil, function() act("home") end)
    local armed = D.live() and D.tel.armed
    UI.bigBtn(1, 16, 13, 2, armed and "IN (T)" or "KALK (T)", nil, colors.lime, nil, function() act("arm") end)
    UI.bigBtn(15, 16, 12, 2, "ACIL 2x (K)", nil, colors.red, nil, function() act("kill") end)
    UI.fillLine(H - 1, colors.black)
    UI.bigBtn(1, H - 1, W, 2, "...  DIGER (M)", nil, colors.lightGray, nil, function() screen = "more" end)
  end

  local function drawMore()
    local W, H = UI.W, UI.H
    local tel = D.tel
    if D.live() then
      UI.text(1, 2, U.fit(string.format(" Irtifa %.0f  Vz %+.1f  Ileri %s", tel.alt or 0, tel.vz or 0,
        tel.vf and string.format("%+.0f", tel.vf) or "-"), W), colors.lightGray)
    else
      status(2)
    end
    local m, mc = D.message()
    if m then UI.text(1, 3, "> " .. U.fit(m, W - 2), mc) end
    UI.titleBar(4, "ELLE KUMANDA (basili tut)")
    holdBtn(1, 5, 6, "<DON", "q", "Q")
    holdBtn(8, 5, 6, "ILERI", "w", "W")
    holdBtn(15, 5, 6, "DON>", "e", "E")
    holdBtn(22, 5, 5, "YUK", "space", "Spc")
    holdBtn(1, 8, 6, "SOL", "a", "A")
    holdBtn(8, 8, 6, "GERI", "s", "S")
    holdBtn(15, 8, 6, "SAG", "d", "D")
    holdBtn(22, 8, 5, "ALC", "leftShift", "Shf")
    holdBtn(1, 11, 12, "VINC IN", "z", "Z")
    holdBtn(14, 11, 13, "VINC TOPLA", "x", "X")
    UI.titleBar(14, "AYARLAR")
    local function row(y, label, bg, fn)
      UI.text(1, y, U.padr(" " .. label, W), colors.black, bg)
      UI.area(1, y, W, y, fn)
    end
    local auto = D.live() and tel.mode == "auto"
    row(15, "G  OTOPILOT " .. (auto and "(ACIK)" or "(nav table)"), auto and colors.yellow or colors.lightBlue,
      function() act("auto") end)
    row(16, "J  DRONUN YERI = EV", colors.lightGray, function() act("sethome") end)
    row(17, "L  UCUS KAYDI AC/KAPA", colors.lightGray, function() act("log") end)
    row(18, "R  DRONE DEGISTIR", colors.lightGray, function() act("pick") end)
    UI.text(1, H, U.fit(" Bu cihazin ID'si: " .. os.getComputerID(), W), colors.gray)
  end

  local function drawFind()
    local L = UI.list("dronefind")
    L:row({ UI.T(" Bu cihazin ID'si: " .. os.getComputerID(), colors.lightGray) })
    if not OS.svc.net.modem then
      L:para("Modem yok! Pocket'a kablosuz ya da ender modem takin.", colors.red, nil, 1)
    elseif #D.found == 0 then
      if U.now() - D.findAt < 3 then L:row({ UI.T(" Araniyor...", colors.yellow) })
      else
        L:para("Drone bulunamadi. Drone bilgisayarinda 'drone' calisiyor mu? Kurulumda kumanda ID'leri girildiyse bu cihazin ID'si listede mi? Uzak mesafe icin iki tarafta da ender modem olmali.", colors.red, nil, 1)
      end
    else
      L:header("BULUNANLAR")
    end
    for _, e in ipairs(D.found) do
      local id, name = e.id, e.name
      L:row({ UI.T(" " .. U.fit(tostring(name or "drone") .. " #" .. id, UI.W - 2), colors.white) }, function()
        D.pick(id, name)
        screen = "main"
      end)
    end
    L:blank()
    L:button("TEKRAR ARA (R)", colors.lightGray, D.find)
    if D.cfg.drone then
      L:button("GERI (" .. tostring(D.cfg.name or "drone") .. " #" .. D.cfg.drone .. ")", colors.lightGray,
        function() screen = "main" end)
    end
    L:draw(2, UI.H)
  end

  ---------------------------------------------------------------- uygulama arayuzu
  function self.title()
    local live = D.live()
    local st, col = live and "BAGLI" or "YOK", live and colors.lime or colors.red
    if screen == "find" then return "DRONE SEC" end
    if screen == "more" then return "DRONE: DIGER", st, col end
    return "DRONE " .. tostring(D.cfg.name or "#" .. tostring(D.cfg.drone)), st, col
  end

  function self.draw()
    if screen == "more" then drawMore()
    elseif screen == "find" then drawFind()
    else drawMain() end
  end

  function self.back()
    if screen == "more" then releaseAll(); screen = "main"; return true end
    if screen == "find" and D.cfg.drone then screen = "main"; return true end
    return false
  end

  function self.event(ev)
    local e = ev[1]
    if e == "mouse_click" then
      local b = UI.hit(ev[3], ev[4])
      if b and b.hold then
        if touchKey then release(touchKey) end
        touchKey = b.hold
        press(b.hold)
        return true
      end
    elseif e == "mouse_up" then
      if touchKey then release(touchKey); touchKey = nil; return true end
    elseif e == "key" then
      local k, rep = ev[2], ev[3]
      if screen == "more" then
        if KEYAX[k] then if not rep then press(k) end; return true end
        if KMORE[k] then if not rep then act(KMORE[k]) end; return true end
      elseif screen == "main" then
        if KMAIN[k] then if not rep then act(KMAIN[k]) end; return true end
      end
    elseif e == "key_up" then
      if held[ev[2]] then release(ev[2]); return true end
    elseif e == "char" then
      if screen == "find" and ev[2] == "r" then D.find(); return true end
      return screen ~= "find"   -- kisayol harfleri baska yere gitmesin
    end
    return false
  end

  return self
end

return A
