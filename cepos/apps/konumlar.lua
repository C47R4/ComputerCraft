-- KONUMLAR: kayitli konumlar (waypoints servisi). Liste -> ayrinti (hedef yap, yol tarifi,
-- haritada goster, duzenle) -> form (isim, renk, X/Y/Z, POZISYONUM).
-- Baska uygulamalar formu dogrudan acabilir:
--   OS.open("konumlar", { new = true | {x,y,z} }, function(kayit) ... end)  -- yeni (kayit ya da nil)
--   OS.open("konumlar", { edit = id })                                     -- duzenle
-- Bu sekilde acilinca kaydet / iptal / sil uygulamayi kapatir ve sonucu cagirana dondurur.
local A = { name = "KONUMLAR", color = colors.pink, gpsFast = true }

local AXES = { "x", "y", "z" }

function A.summary()
  local WP = OS.svc.waypoints
  local n = #WP.list
  if n == 0 then return "kayitli konum yok", colors.gray end
  local near = WP.sorted(OS.svc.gps.me)[1]
  if near and near.r then return n .. " konum, en yakin: " .. near.w.name, colors.black end
  return n .. " konum", colors.black
end

function A.new(args)
  local WP, T = OS.svc.waypoints, OS.svc.target
  local self = {}
  local screen = "list"      -- list | detail | form
  local direct = false       -- form baska uygulamadan acildi: bitince kapan
  local selId                -- ayrintisi acik konum
  local F, ed                -- form ve duzenleme durumu { id, color, err, delAt }

  local function openForm(w, pos)
    ed = { id = w and w.id, color = w and w.color or WP.nextColor() }
    local p = w or (type(pos) == "table" and pos) or nil
    F = UI.form({
      { id = "name", kind = "text", max = WP.NAME_MAX, value = w and w.name or "" },
      { id = "x", kind = "int", value = p and p.x or "" },
      { id = "y", kind = "int", value = p and p.y or "" },
      { id = "z", kind = "int", value = p and p.z or "" },
    })
    screen = "form"
  end

  local function leaveForm(result)
    if direct then OS.finish(result); return end
    screen = (ed and ed.id and WP.get(ed.id)) and "detail" or "list"
    F, ed = nil, nil
  end

  if args.edit and WP.get(args.edit) then
    direct = true
    openForm(WP.get(args.edit))
  elseif args.new then
    direct = true
    openForm(nil, args.new)
  end

  ---------------------------------------------------------------- form islemleri
  local function mine()
    local me = OS.svc.gps.pos()
    if not me then ed.err = "GPS yok, konumun bilinmiyor"; return end
    F:set("x", me.x); F:set("y", me.y); F:set("z", me.z)
    F:focusOn("y")   -- cogunlukla yukseklik degistirilir (orn. 2 blok ust)
    ed.err = nil
  end

  local function nudge(axis, d)
    local me = OS.svc.gps.me
    local n = F:int(axis) or (me and me[axis]) or 0
    F:set(axis, n + d)
    F:focusOn(axis)
    ed.err = nil
  end

  local function save()
    local name = F:get("name"):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then ed.err = "Bir isim yaz"; F:focusOn("name"); return end
    local c = {}
    for _, a in ipairs(AXES) do
      c[a] = F:int(a)
      if not c[a] then
        ed.err = a:upper() .. (F:get(a) == "" and " bos (POZISYONUM'a bas ya da yaz)" or " bir tam sayi olmali")
        F:focusOn(a)
        return
      end
    end
    local w, ok = WP.put({ id = ed.id, name = name, color = ed.color, x = c.x, y = c.y, z = c.z })
    if not ok then ed.err = "Kaydedilemedi (disk dolu?)"; return end
    if not direct then selId = w.id; ed.id = w.id end
    leaveForm(w)
  end

  local function delete()
    if not ed.id then return end
    if not ed.delAt or U.now() - ed.delAt > 2 then ed.delAt, ed.err = U.now(), "Silmek icin SIL'e tekrar bas"; return end
    if not WP.remove(ed.id) then ed.err = "Silinemedi (disk?)"; return end
    ed.id = nil
    leaveForm(nil)
  end

  local function drawForm()
    local W, H = UI.W, UI.H
    UI.text(2, 3, "ISIM", colors.lightGray)
    F:draw("name", 2, 4, W - 2)
    UI.text(2, 6, "RENK", colors.lightGray)
    for i, c in ipairs(WP.COLORS) do
      local x, y = 2 + (i - 1) % 6 * 4, 7 + math.floor((i - 1) / 6)
      UI.text(x, y, c == ed.color and "[  ]" or "    ", UI.ink(c), c)
      UI.area(x, y, x + 3, y, function() ed.color = c end)
    end
    UI.text(2, 10, "KORDINAT", colors.lightGray)
    for i, a in ipairs(AXES) do
      local y = 10 + i
      UI.text(2, y, a:upper(), colors.white)
      F:draw(a, 4, y, 12)
      UI.btn(17, y, " - ", colors.gray, colors.white, function() nudge(a, -1) end)
      UI.btn(21, y, " + ", colors.gray, colors.white, function() nudge(a, 1) end)
    end
    UI.btn(2, 15, U.padr(" POZISYONUM", W - 2), colors.cyan, colors.black, mine)
    local me = OS.svc.gps.pos()
    UI.text(2, 16, U.fit(me and ("sen: " .. U.key(me)) or "GPS yok", W - 2), me and colors.gray or colors.orange)
    if ed.err then UI.text(2, 17, U.fit(ed.err, W - 2), colors.red) end
    UI.fillLine(H, colors.gray)
    local x = UI.btn(1, H, " KAYDET ", colors.lime, colors.black, save) + 1
    UI.btn(x, H, " IPTAL ", colors.lightGray, colors.black, function() leaveForm(nil) end)
    if ed.id then
      local armed = ed.delAt and U.now() - ed.delAt <= 2
      UI.btn(W - 4, H, " SIL ", armed and colors.red or colors.lightGray, armed and colors.white or colors.black, delete)
    end
  end

  ---------------------------------------------------------------- liste / ayrinti
  local function drawList()
    local W = UI.W
    local L = UI.list("konumlar")
    L:button("+ YENI KONUM", colors.lime, function() openForm(nil) end)
    local list = WP.sorted(OS.svc.gps.me)
    if #list == 0 then
      L:blank()
      L:para("Henuz kayitli konum yok. Isim, renk ve koordinat yazarak ekle; POZISYONUM durdugun yeri doldurur.",
        colors.gray, nil, 1)
    end
    for _, e in ipairs(list) do
      local wp = e.w
      local id = wp.id
      local mark = T.is("wp", id) and ">" or " "
      L:row({ UI.T(" ", nil, wp.color), UI.T(mark .. U.padr(wp.name, 10) .. " ", T.is("wp", id) and colors.yellow or colors.white),
        UI.T(U.fit(e.r and U.routeShort(e.r) or U.key(wp), W - 13), colors.lightGray) },
        function() selId, screen = id, "detail" end)
    end
    L:draw(2, UI.H)
  end

  local function drawDetail()
    local W = UI.W
    local w = WP.get(selId)
    if not w then screen = "list"; return drawList() end
    local L = UI.list("konum:" .. w.id)
    L:row({ UI.T(" ", nil, w.color), UI.T(" " .. w.name, colors.white) })
    L:row({ UI.T(" " .. U.key(w), colors.lightGray) })
    local rt = U.route(OS.svc.gps.me, w)
    L:row({ UI.T(" " .. U.fit(rt and ("Sana: " .. U.routeShort(rt)) or "GPS yok", W - 1), colors.cyan) })
    L:blank()
    local h = { kind = "wp", id = w.id }
    L:button("YOL TARIFI", colors.lime, function() T.set(h); OS.open("pusula") end)
    L:button("HARITADA GOSTER", colors.cyan, function() OS.open("harita", { target = h, center = true }) end)
    if not T.is("wp", w.id) then
      L:button("HEDEF YAP", colors.yellow, function() T.set(h) end)
    else
      L:row({ UI.T(" (su anki hedef)", colors.gray) })
    end
    L:button("DUZENLE / SIL", colors.lightGray, function() openForm(w) end)
    L:draw(2, UI.H)
  end

  ---------------------------------------------------------------- uygulama arayuzu
  function self.title()
    if screen == "form" then return ed.id and "KONUM DUZENLE" or "YENI KONUM" end
    if screen == "detail" then return "KONUM" end
    return "KONUMLAR", #WP.list .. " kayit"
  end

  function self.draw()
    if screen == "form" then drawForm()
    elseif screen == "detail" then drawDetail()
    else drawList() end
  end

  function self.back()
    if screen == "form" then leaveForm(nil); return true end
    if screen == "detail" then screen = "list"; return true end
    return false
  end

  function self.event(ev)
    if screen ~= "form" then return false end
    local e = ev[1]
    if e == "char" then F:type(ev[2]); ed.err = nil; return true end
    if e == "paste" then F:paste(ev[2]); return true end
    if e == "key" then
      local r = F:key(ev[2])
      if r == "submit" then save() elseif r then ed.err = nil end
      return r and true or false
    end
    return false
  end

  return self
end

return A
