-- MADENCI TAKIP: hivemind ekiplerinin, turtle'larin ve uyarilarin durumu (hive servisi).
-- SALT OKUNUR: hive servisi kontrolcuye sadece soru sorar, turtle'lara komut gitmez.
-- Sekmeler: EKIP | HARITA | LISTE | ! (uyarilar). Ayrinti sayfalari ic yiginda (geri ile doner).
-- "HARITADA GOSTER" harita uygulamasini, "YOL TARIFI" pusulayi acar (hedef servisine yazarak).
-- Acilis argumani: { turtle = id } -> dogrudan o turtle'in sayfasi.
local A = { name = "MADENCI TAKIP", color = colors.lime, single = true }

local STATE_TR = {
  idle = "BOSTA", ready = "HAZIR", deploying = "YERLESIYOR", mining = "KAZIYOR", paused = "DURAKLADI",
  recalling = "DONUYOR", parked = "PARK", error = "HATA",
}
local STATE_COLOR = {
  idle = colors.lightGray, ready = colors.cyan, deploying = colors.yellow, mining = colors.lime,
  paused = colors.orange, recalling = colors.magenta, parked = colors.white, error = colors.red,
}
local AGENT_TR = {
  ["goto"] = "yuruyor", vein = "damar kaziyor", follow = "konvoyda", park = "park ediyor", service = "hizmet aliyor",
  feed = "yakit veriyor", approach = "yaklasiyor", idle = "bekliyor", stop = "durdu", calibrate = "GPS ayari",
  ["yol veriyor"] = "yol veriyor", boot = "aciliyor",
}
local KIND_TR = { solo = "SOLO", group = "GRUP", swarm = "SURU" }
local SLOT_TR = { leader = "lider" }
local SEV_COLOR = { crit = colors.red, warn = colors.orange, info = colors.lightBlue }
local SEV_TR = { crit = "KRITIK", warn = "UYARI", info = "bilgi" }
local SEV_N = { crit = 3, warn = 2, info = 1 }
local DIR_TR = { [0] = "kuzey", [1] = "dogu", [2] = "guney", [3] = "bati" }
local DIR_NAME_TR = { north = "kuzey", east = "dogu", south = "guney", west = "bati" }

local function stateText(t)
  if t.state == "parked" then return t.outpost and "KARAKOLDA" or "PARK" end
  return STATE_TR[t.state] or tostring(t.state or "?"):upper()
end

local function fuelColor(f)
  if f > 0.4 then return colors.lime elseif f > 0.15 then return colors.yellow end
  return colors.red
end


local W = UI.W
local L                 -- o anki sayfa listesi (cizimde kurulur)
local tab = "ekip"      -- ekip | liste | uyari
local stack = {}        -- ayrinti sayfalari: {kind="team",name} {kind="turtle",id} {kind="alert",key}

local function S() return OS.svc.hive.data() end
local function push(page) stack[#stack + 1] = page; UI.cur = nil end
local function showMap(h) OS.open("harita", { target = h, center = true }) end
local function showNav(h) OS.open("pusula", { target = h }) end

function A.summary()
  local hive = OS.svc.hive
  if not OS.svc.net.modem then return "modem yok", colors.red end
  local on, tot, n = hive.summary()
  if on and hive.connected() then
    return ("%d/%d turtle, %s"):format(on, tot, n > 0 and (n .. " uyari") or "sorun yok"), n > 0 and colors.red or colors.black
  end
  if hive.ctl then return "kontrolcu #" .. hive.ctl .. " cevap vermiyor", colors.red end
  if on then return "son veri " .. U.dur(U.now() - hive.statusAt) .. " once", colors.gray end
  if hive.absent() then return "kontrolcu yok", colors.gray end
  return "kontrolcu araniyor...", colors.gray
end

---------------------------------------------------------------- sayfalar
local function memberRow(t)
  local s = S()
  local m = s and s.byId[t.id] or t
  local ch = m.char or "?"
  local col, st
  if not m.online then
    col, st = colors.red, m.seenAgo and ("KAYIP " .. U.dur(m.seenAgo)) or "hic baglanmadi"
  elseif m.full then
    col, st = colors.orange, "envanter dolu"
  else
    col, st = m.busy and colors.yellow or colors.white, AGENT_TR[m.state] or tostring(m.state)
  end
  local head = ("%s#%-4d"):format(ch, m.id)
  local f = (m.fuel or 0) / math.max(1, m.fuelCap or 5000)
  L:row({ UI.T(head, col), UI.B(f, 4, fuelColor(f)), UI.T(" " .. U.fit(st, W - #head - 5), col) }, function() push({ kind = "turtle", id = m.id }) end)
end

local function alertRow(a)
  local bg = a.acked and colors.gray or SEV_COLOR[a.sev] or colors.gray
  local lines = U.wrap(a.text, W - 2)
  for i = 1, math.min(2, #lines) do
    L:row({ UI.T(U.padr((i == 1 and "! " or "  ") .. lines[i], W), colors.black, bg) }, function() push({ kind = "alert", key = a.key }) end, bg)
  end
end

local function teamSummary(t)
  local stc = STATE_COLOR[t.state] or colors.lightGray
  local st = " " .. stateText(t) .. " "
  local name = U.fit(t.name, W - #st - 6)
  local fn = function() push({ kind = "team", name = t.name }) end
  local tag = (KIND_TR[t.kind] or "?")
  local alertMark = t.alert and "!" or " "
  L:row({ UI.T(alertMark, colors.black, t.alert and SEV_COLOR[t.alert] or nil), UI.T(name .. " ", colors.white), UI.T(tag, colors.lightGray),
    UI.T(string.rep(" ", math.max(1, W - 1 - #name - 1 - #tag - #st))), UI.T(st, colors.black, stc) }, fn)
  local msg = t.msg or ""
  if t.state == "recalling" and t.returnWhy then msg = "Donus: " .. t.returnWhy end
  L:row({ UI.T(" " .. U.fit(msg, W - 1), colors.lightGray) }, fn)
  local pct = ("%3d%%"):format(math.floor((t.prog or 0) * 100 + 0.5))
  L:row({ UI.T(" Rota ", colors.lightGray), UI.B(t.prog, W - 11, colors.lime), UI.T(pct, colors.white) }, fn)
  local on = ("%d/%d"):format(t.on or 0, t.tot or 0)
  local segs = { UI.T(" " .. on .. " ", (t.on or 0) < (t.tot or 0) and colors.red or colors.lightGray) }
  if t.minFuel then segs[#segs + 1] = UI.T("yakit " .. U.num(t.minFuel) .. " ", t.minFuel < 500 and colors.red or colors.lightGray) end
  if t.auto then segs[#segs + 1] = UI.T("OTO", colors.lime) end
  if t.autoY then segs[#segs + 1] = UI.T(" y" .. t.autoY, colors.gray) end
  L:row(segs, fn)
  L:blank()
end

local function pageTeams()
  local s = S()
  local n = 0
  for _, t in ipairs(s.teams) do
    if not t.parent then n = n + 1; teamSummary(t) end
  end
  if n == 0 then
    L:para("Henuz ekip yok. Kontrolcunun panelinden ya da terminalinden ekip kurun.", colors.gray)
  end
  local free = 0
  for _, t in ipairs(s.turtles) do if not t.unit then free = free + 1 end end
  if free > 0 then L:row({ UI.T(" " .. free .. " turtle bosta (LISTE)", colors.gray) }, function() tab, stack = "liste", {} end) end
end

local function pageTeam(name)
  local s = S()
  local t = s.byTeam[name]
  if not t then L:para("Ekip bulunamadi: " .. tostring(name), colors.red); return end
  L:row({ UI.T(" " .. (KIND_TR[t.kind] or "?"), colors.lightGray), UI.T(t.outpost and ("  karakol: " .. t.outpost) or "  karakol yok", colors.gray) })
  local st = " " .. stateText(t) .. " "
  L:row({ UI.T(st, colors.black, STATE_COLOR[t.state] or colors.lightGray),
    UI.T(t.auto and " OTOMATIK KAZI" or (t.parent and (" suru: " .. t.parent) or " otomatik kapali"), t.auto and colors.lime or colors.gray) })
  if t.stateAge then L:row({ UI.T(" " .. U.dur(t.stateAge) .. "'dir bu durumda", colors.gray) }) end
  local msg = t.msg or ""
  if t.state == "recalling" and t.returnWhy then msg = "Donus sebebi: " .. t.returnWhy end
  if msg ~= "" then L:para(msg, colors.lightGray, nil, 1) end
  if t.autoY then
    if t.autoN then
      local leg = t.autoLeg and (t.autoLeg == 2 and " alt kat" or " ust kat") or ""
      L:row({ UI.T((" y=%d%s serit %s/%d"):format(t.autoY, leg, tostring(t.autoIdx or "?"), t.autoN), colors.white) })
    else
      local leg = t.autoLeg and (t.autoLeg == 2 and " donus" or " gidis") or ""
      L:row({ UI.T((" Kat y=%d %s (%s/4)%s"):format(t.autoY, DIR_NAME_TR[t.autoDir] or tostring(t.autoDir or "?"),
        tostring(t.autoIdx or "?"), leg), colors.white) })
    end
    L:row({ UI.T((" %d rota bitti"):format(t.routes or 0), colors.lightGray) })
  end
  local pct = ("%3d%%"):format(math.floor((t.prog or 0) * 100 + 0.5))
  L:row({ UI.T(" Rota ", colors.lightGray), UI.B(t.prog, W - 11, colors.lime), UI.T(pct, colors.white) })
  L:row({ UI.T((" Ekip %d/%d cevrimici"):format(t.on or 0, t.tot or 0), (t.on or 0) < (t.tot or 0) and colors.red or colors.lightGray) })
  if t.minFuel then L:row({ UI.T(" En dusuk yakit " .. U.num(t.minFuel), t.minFuel < 500 and colors.red or colors.lightGray) }) end
  if t.tripAge then L:row({ UI.T((" Sefer %s, %s blok"):format(U.dur(t.tripAge), U.num(t.tripMined)), colors.lightGray) }) end
  local leader = OS.svc.hive.teamLeader(t)
  if leader then
    local lp = s.byId[leader].pos
    local rt = U.route(OS.svc.gps.me, lp)
    if rt then L:row({ UI.T(" Sana: " .. U.fit(U.routeShort(rt), W - 7), colors.cyan) }) end
    L:button("HARITADA GOSTER", colors.cyan, function() showMap({ kind = "turtle", id = leader }) end)
  end
  local any = false
  for _, a in ipairs(s.alerts) do
    if a.ent == name and not a.acked and a.sev ~= "info" then
      if not any then L:header("UYARILAR"); any = true end
      alertRow(a)
    end
  end
  L:header("TURTLE'LAR")
  if #t.members == 0 then L:row({ UI.T(" (bos ekip)", colors.gray) }) end
  local group
  for _, m in ipairs(t.members) do
    if m.group and m.group ~= group then
      group = m.group
      local g = s.byTeam[group]
      local gname = group
      L:row({ UI.T(" " .. group .. " ", colors.cyan), UI.T(g and stateText(g) or "", g and STATE_COLOR[g.state] or colors.gray) },
        function() push({ kind = "team", name = gname }) end)
    end
    memberRow(m)
  end
end

local function pageTurtle(id)
  local s = S()
  local m = s.byId[id]
  if not m then L:para("Turtle bulunamadi: #" .. tostring(id), colors.red); return end
  L:row({ UI.T((" %s %s"):format(tostring(m.kind or "?"), m.label and ("'" .. m.label .. "'") or ""), colors.lightGray) })
  if m.unit then
    L:row({ UI.T(" " .. m.unit .. " / " .. (SLOT_TR[m.slot] or m.slot or "?"), colors.cyan) },
      function() push({ kind = "team", name = m.top or m.unit }) end)
  else
    L:row({ UI.T(" (bosta, ekipte degil)", colors.gray) })
  end
  if m.online then
    L:row({ UI.T(" Cevrimici", colors.lime), UI.T(" - " .. (AGENT_TR[m.state] or tostring(m.state)), colors.white) })
  else
    L:row({ UI.T(" CEVRIMDISI", colors.red), UI.T(m.seenAgo and (" " .. U.dur(m.seenAgo) .. " once") or " (hic)", colors.red) })
  end
  L:row({ UI.T(" Konum ", colors.lightGray), UI.T(U.key(m.pos), colors.white), UI.T(m.dir and (" " .. (DIR_TR[m.dir % 4] or "")) or "", colors.gray) })
  local rt = U.route(OS.svc.gps.me, m.pos)
  if rt then L:row({ UI.T(" Sana: " .. U.fit(U.routeShort(rt), W - 7), colors.cyan) }) end
  local f = (m.fuel or 0) / math.max(1, m.fuelCap or 5000)
  L:row({ UI.T(" Yakit ", colors.lightGray), UI.B(f, 8, fuelColor(f)), UI.T(" " .. U.num(m.fuel or 0), colors.white) })
  L:row({ UI.T((" Komur %s  bos slot %s"):format(tostring(m.fuelItems or 0), tostring(m.free or "?")), colors.lightGray) })
  if m.full then L:row({ UI.T(" ENVANTER DOLU", colors.orange) }) end
  if m.op then L:row({ UI.T((" Is: %s (%s)"):format(AGENT_TR[m.op] or m.op, U.dur(m.opAge)), colors.yellow) }) end
  if m.lastOk ~= nil then
    L:row({ UI.T(" Son is: ", colors.lightGray), UI.T(m.lastOk and "basarili" or ("basarisiz: " .. tostring(m.lastWhy)), m.lastOk and colors.lime or colors.orange) })
  end
  if (m.failStreak or 0) >= 2 then
    L:para(("Art arda %d basarisiz: %s"):format(m.failStreak, tostring(m.failWhy)), colors.orange, nil, 1)
  end
  if m.movedAgo and m.movedAgo > 60 and m.online then
    L:row({ UI.T(" " .. U.dur(m.movedAgo) .. "'dir kipirdamadi", colors.gray) })
  end
  local a = m.acc or {}
  L:row({ UI.T((" Toplam %s blok, %s cevher"):format(U.num(a.mined), U.num(a.ores)), colors.lightGray) })
  L:row({ UI.T((" %s damar, %s yol"):format(U.num(a.veins), U.num(a.dist)), colors.lightGray) })
  if (a.fed or 0) > 0 or (a.dep or 0) > 0 then
    L:row({ UI.T((" %s komur verdi, %s birakti"):format(U.num(a.fed), U.num(a.dep)), colors.lightGray) })
  end
  if m.pos then
    L:button("HARITADA GOSTER", colors.cyan, function() showMap({ kind = "turtle", id = m.id }) end)
    L:button("YOL TARIFI", colors.lime, function() showNav({ kind = "turtle", id = m.id }) end)
  end
  local any = false
  for _, al in ipairs(s.alerts) do
    if al.mid == id and not al.acked then
      if not any then L:header("UYARILAR"); any = true end
      alertRow(al)
    end
  end
end

local function pageTurtles()
  local s = S()
  local on = 0
  for _, t in ipairs(s.turtles) do if t.online then on = on + 1 end end
  L:row({ UI.T((" %d turtle, %d cevrimici"):format(#s.turtles, on), on < #s.turtles and colors.orange or colors.lightGray) })
  if #s.turtles == 0 then L:para("Henuz turtle yok.", colors.gray) end
  local lastTop = false
  local list = {}
  for _, t in ipairs(s.turtles) do list[#list + 1] = t end
  table.sort(list, function(a, b)
    local ta, tb = a.top or "~", b.top or "~"
    if ta ~= tb then return ta < tb end
    return a.id < b.id
  end)
  for _, t in ipairs(list) do
    local tp = t.top or false
    if tp ~= lastTop then
      lastTop = tp
      L:header(tp and tp or "BOSTA")
    end
    memberRow(t)
  end
end

local function pageAlerts()
  local s = S()
  for _, a in ipairs(s.alerts) do alertRow(a) end
  if #s.alerts == 0 then L:row({ UI.T(" Uyari yok, her sey yolunda.", colors.lime) }) end
  if #s.outposts > 0 then
    L:header("KARAKOLLAR")
    for _, o in ipairs(s.outposts) do
      local col = (o.server and not o.online) and colors.red or (o.warn and colors.orange or colors.white)
      local pos, label = o.pos, "K " .. o.name
      L:row({ UI.T(" K " .. U.fit(o.name, 10), col), UI.T(" " .. U.key(o.pos), colors.gray) },
        pos and function() showMap({ kind = "pos", pos = pos, label = label }) end)
      if o.server and not o.online then L:row({ UI.T("   sunucu cevrimdisi", colors.red) }) end
      if o.warn then L:para(o.warn, colors.orange, nil, 3) end
    end
  end
end

local function pageAlert(k)
  local s = S()
  local a = s.alertByKey[k]
  if not a then L:para("Bu uyari kapandi (sorun cozuldu).", colors.lime); return end
  L:row({ UI.T(" " .. (SEV_TR[a.sev] or a.sev) .. " ", colors.black, SEV_COLOR[a.sev]), UI.T(" " .. U.dur(a.age) .. "'dir", colors.lightGray) })
  L:para(a.text, colors.white, nil, 1)
  if a.hint then
    L:blank()
    L:para("Ne yapmali: " .. a.hint, colors.lightGray, nil, 1)
  end
  if a.acked then L:row({ UI.T(" (kontrolcude gizlenmis)", colors.gray) }) end
  L:blank()
  local pos = a.pos
  if a.mid then
    local m = s.byId[a.mid]
    if m then
      local mid = a.mid
      L:button("TURTLE #" .. mid, colors.lightBlue, function() push({ kind = "turtle", id = mid }) end)
      if m.pos then
        L:button("HARITADA GOSTER", colors.cyan, function() showMap({ kind = "turtle", id = mid }) end)
        L:button("YOL TARIFI", colors.lime, function() showNav({ kind = "turtle", id = mid }) end)
      end
      pos = nil
    end
  end
  if pos then
    L:button("HARITADA GOSTER " .. U.key(pos), colors.cyan, function() showMap({ kind = "pos", pos = pos, label = "uyari" }) end)
  end
  if a.ent and s.byTeam[a.ent] then
    local ent = a.ent
    L:button("EKIP: " .. ent, colors.lightBlue, function() push({ kind = "team", name = ent }) end)
  end
end


---------------------------------------------------------------- sekmeler
local TABS = {
  { id = "ekip", label = "EKIP" },
  { id = "harita", label = "HARITA" },
  { id = "liste", label = "LISTE" },
  { id = "uyari", label = "!" },
}

local function drawTabs()
  UI.fillLine(2, colors.gray)
  local x = 1
  for _, tb in ipairs(TABS) do
    local label = tb.label
    local bg = (tab == tb.id and #stack == 0) and colors.white or colors.lightGray
    local fg = colors.black
    if tb.id == "uyari" then
      local _, _, n, worst = OS.svc.hive.summary()
      n = n or 0
      label = n > 0 and ("!" .. n) or "ok"
      if n > 0 and tab ~= "uyari" then bg = SEV_COLOR[worst] end
      if n == 0 and tab ~= "uyari" then fg = colors.green end
    end
    local fn
    if tb.id == "harita" then fn = function() OS.open("harita") end
    else fn = function() tab, stack, UI.cur = tb.id, {}, nil end end
    x = UI.btn(x, 2, " " .. label .. " ", bg, fg, fn)
    if x > W then break end
  end
end

local function pageKey()
  local p = stack[#stack]
  if p then return "madenci:" .. p.kind .. ":" .. tostring(p.name or p.id or p.key) end
  return "madenci:" .. tab
end

local function draw()
  W = UI.W
  L = UI.list(pageKey())
  drawTabs()
  local hive = OS.svc.hive
  local s = S()
  if not s then
    if hive.ctl then L:para("Kontrolcu #" .. hive.ctl .. " bulundu, veri bekleniyor...", colors.yellow, nil, 1)
    else
      L:para("Kontrolcu araniyor...", colors.yellow, nil, 1)
      L:blank()
      L:para("Madenci sistemi (hivemind) kurulu degilse bu bolum bos kalir; diger uygulamalar yine calisir.", colors.lightGray, nil, 1)
      L:blank()
      L:para("Kontrolcu acik mi, menzilde mi? Uzak mesafe icin pocket'a ender modem takin. Kontrolcude hivemind guncel olmali (lib/viewsrv.lua).", colors.gray, nil, 1)
    end
    L:draw(3, UI.H)
    return
  end
  local p = stack[#stack]
  if p then
    if p.kind == "team" then pageTeam(p.name)
    elseif p.kind == "turtle" then pageTurtle(p.id)
    elseif p.kind == "alert" then pageAlert(p.key) end
  else
    if tab == "ekip" then pageTeams()
    elseif tab == "liste" then pageTurtles()
    elseif tab == "uyari" then pageAlerts() end
  end
  L:draw(3, UI.H)
end

function A.new(args)
  local self = { draw = draw }

  function self.reopen(a)
    a = a or {}
    if a.turtle then stack = { { kind = "turtle", id = a.turtle } } else stack = {} end
  end
  self.reopen(args)

  function self.title()
    local p = stack[#stack]
    local title = "MADENCILER"
    if p then
      title = (p.kind == "team" and p.name) or (p.kind == "turtle" and ("Turtle #" .. p.id)) or "Uyari"
    end
    return title, OS.svc.hive.connText()
  end

  function self.back()
    if #stack > 0 then table.remove(stack); UI.cur = nil; return true end
    return false
  end

  function self.event(ev)
    if ev[1] == "key" and ev[2] == keys.tab then
      local order = { "ekip", "liste", "uyari" }
      for i, id in ipairs(order) do
        if id == tab then tab = order[i % #order + 1]; break end
      end
      stack, UI.cur = {}, nil
      return true
    elseif ev[1] == "char" and ev[2] >= "1" and ev[2] <= "4" then
      local id = TABS[tonumber(ev[2])].id
      if id == "harita" then OS.open("harita") else tab, stack, UI.cur = id, {}, nil end
      return true
    end
    return false
  end

  return self
end

return A
