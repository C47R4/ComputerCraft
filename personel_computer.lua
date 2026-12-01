-- Cep bilgisayari (pocket computer) uygulamasi
--
--   MADENCI TAKIP : hivemind kontrolcusunden ekiplerin, turtle'larin ve uyarilarin durumu,
--                   kus bakisi harita. SALT OKUNUR: uygulama sadece kontrolcuyle, ayri bir
--                   protokolde ("hivemind_view") konusur; turtle'lara hicbir mesaj gondermez,
--                   kontrolcuye de komut veremez (sadece soru sorar).
--   DEPO DURUMU   : storage_server.lua'dan doluluk bilgisi.
--
-- Dokunmatik (gelismis pocket) ya da klavyeyle kullanilir:
--   Backspace geri | Tab sekme | yukari/asagi sec | Enter ac | haritada oklar kaydir, +/- kat,
--   z yakinlastir, o ortala, b beni takip et.
-- Kontrolcude hivemind'in bu ozelligi bilen surumu (lib/viewsrv.lua) calismali.

local VIEW_PROTO = "hivemind_view"
local STORAGE_PROTO = "storage_data_ping"
local REFRESH = 2        -- (sn) durum/harita yenileme
local LOST_AFTER = 10    -- (sn) bu kadar cevap gelmezse "baglanti yok"

local W, H = term.getSize()
local keys = keys or {}

---------------------------------------------------------------- yardimcilar
local function now() return os.epoch("utc") / 1000 end

local function hex(c) return string.format("%x", math.floor(math.log(c) / math.log(2) + 0.5)) end

local function dur(sec)
  sec = math.max(0, math.floor(sec or 0))
  if sec < 60 then return sec .. " sn" end
  if sec < 3600 then return math.floor(sec / 60) .. " dk" end
  local h, m = math.floor(sec / 3600), math.floor(sec % 3600 / 60)
  return h .. " sa" .. (m > 0 and (" " .. m .. " dk") or "")
end

local function num(n)
  local s = tostring(math.floor((n or 0) + 0.5))
  local neg = s:sub(1, 1) == "-"
  if neg then s = s:sub(2) end
  s = s:reverse():gsub("(%d%d%d)", "%1."):reverse():gsub("^%.", "")
  return (neg and "-" or "") .. s
end

local function fit(s, w)
  s = tostring(s or "")
  if w < 1 then return "" end
  if #s > w then return s:sub(1, w) end
  return s
end

local function padr(s, w) s = fit(s, w); return s .. string.rep(" ", w - #s) end

local function wrap(s, w)
  local lines, cur = {}, ""
  for word in tostring(s or ""):gmatch("%S+") do
    while #word > w do
      if cur ~= "" then lines[#lines + 1] = cur; cur = "" end
      lines[#lines + 1] = word:sub(1, w)
      word = word:sub(w + 1)
    end
    if cur == "" then cur = word
    elseif #cur + 1 + #word <= w then cur = cur .. " " .. word
    else lines[#lines + 1] = cur; cur = word end
  end
  if cur ~= "" then lines[#lines + 1] = cur end
  return lines
end

local function key(p) return p and (p.x .. "," .. p.y .. "," .. p.z) or "?" end
local function short(n) return (tostring(n or "?"):gsub("^minecraft:", "")) end

---------------------------------------------------------------- metinler / renkler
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

---------------------------------------------------------------- cizim
local buttons = {}

local function text(x, y, s, fg, bg)
  if y < 1 or y > H or x > W then return end
  s = tostring(s)
  if x < 1 then s = s:sub(2 - x); x = 1 end
  s = s:sub(1, W - x + 1)
  term.setCursorPos(x, y)
  term.setTextColor(fg or colors.white)
  term.setBackgroundColor(bg or colors.black)
  term.write(s)
end

local function btn(x, y, label, bg, fg, fn)
  text(x, y, label, fg or colors.black, bg or colors.lightGray)
  buttons[#buttons + 1] = { x1 = x, x2 = math.min(W, x + #label - 1), y = y, fn = fn }
  return x + #label
end

local function fillLine(y, bg)
  text(1, y, string.rep(" ", W), colors.white, bg or colors.black)
end

local function bar(x, y, w, frac, col)
  if w < 1 then return end
  frac = math.max(0, math.min(1, frac or 0))
  local n = math.floor(frac * w + 0.5)
  term.setCursorPos(x, y)
  term.setBackgroundColor(col or colors.lime)
  term.write(string.rep(" ", n))
  term.setBackgroundColor(colors.gray)
  term.write(string.rep(" ", w - n))
end

---------------------------------------------------------------- ag
local Net = {
  ctl = nil, lastReply = 0, lastHello = 0, rid = 0,
  status = nil, statusAt = 0, statusSent = 0,
  map = nil, mapSent = 0, mapSentKey = nil, mapPending = nil,
  cell = nil,
}

local function openModems()
  local any = false
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.getType(n) == "modem" then
      if not rednet.isOpen or not rednet.isOpen(n) then rednet.open(n) end
      any = true
    end
  end
  return any
end

local function nextRid() Net.rid = Net.rid + 1; return Net.rid end

local function ask(msg)
  if not Net.ctl then return nil end
  msg.rid = nextRid()
  rednet.send(Net.ctl, msg, VIEW_PROTO)
  return msg.rid
end

local function connected() return Net.ctl ~= nil and now() - Net.lastReply < LOST_AFTER end

-- Durum verisini kolay erisim icin indeksle
local function indexStatus(S)
  S.byId, S.byTeam, S.alertByKey = {}, {}, {}
  for _, t in ipairs(S.turtles or {}) do S.byId[t.id] = t end
  for _, t in ipairs(S.teams or {}) do S.byTeam[t.name] = t end
  for _, a in ipairs(S.alerts or {}) do S.alertByKey[a.key] = a end
  table.sort(S.alerts, function(a, b)
    if a.acked ~= b.acked then return not a.acked end
    if SEV_N[a.sev] ~= SEV_N[b.sev] then return (SEV_N[a.sev] or 0) > (SEV_N[b.sev] or 0) end
    return (a.age or 0) < (b.age or 0)
  end)
end

local function onNet(sender, msg)
  if type(msg) ~= "table" then return false end
  if msg.t == "v_hello" then
    if not Net.ctl or not connected() then Net.ctl = sender end
    if sender == Net.ctl then Net.lastReply = now() end
    return true
  end
  if sender ~= Net.ctl then return false end
  Net.lastReply = now()
  if msg.t == "v_status" then
    indexStatus(msg)
    Net.status, Net.statusAt = msg, now()
    return true
  elseif msg.t == "v_map" then
    if msg.rid == Net.mapPending then Net.mapPending = nil end
    if not Net.map or (msg.rid or 0) >= (Net.map.rid or 0) then Net.map = msg end
    return true
  elseif msg.t == "v_cell" then
    Net.cell = { x = msg.x, y = msg.y, z = msg.z, name = msg.name, at = now() }
    return true
  end
  return false
end

---------------------------------------------------------------- uygulama durumu
local App = {
  screen = "home",     -- home | hive | storage
  tab = "ekip",        -- ekip | harita | liste | uyari
  stack = {},          -- ayrinti sayfalari: {kind="team",name} {kind="turtle",id} {kind="alert",key}
  scroll = {},         -- sayfa basina kaydirma
  cursor = nil,        -- klavye ile secili satir
  running = true,
}

-- Harita
local M = {
  follow = "auto",     -- auto | turtle | me | pin
  target = nil,        -- takip edilen turtle id
  pin = nil,           -- sabit nokta (uyaridan "haritada goster")
  panX = 0, panZ = 0, dy = 0, s = 1,
  me = nil,            -- GPS ile cep bilgisayarinin konumu
  infoUntil = 0,
  press = nil, dragged = false,
}

local function S() return Net.status end

local function top() return App.stack[#App.stack] end

local function push(page) App.stack[#App.stack + 1] = page; App.cursor = nil end

local function back()
  App.cursor = nil
  if #App.stack > 0 then App.stack[#App.stack] = nil
  elseif App.screen ~= "home" then App.screen = "home" end
end

local function pageKey()
  local p = top()
  if p then return p.kind .. ":" .. tostring(p.name or p.id or p.key) end
  return App.screen .. ":" .. App.tab
end

---------------------------------------------------------------- liste gorunumu
-- Bir sayfa satirlardan olusur: { segs = {{t=,fg=,bg=} | {bar=,w=,col=}}, fn = dokununca, bg = satir zemini }
local rows = {}
local function R(segs, fn, bg) rows[#rows + 1] = { segs = segs, fn = fn, bg = bg } end
local function T(t, fg, bg) return { t = t, fg = fg, bg = bg } end
local function B(frac, w, col) return { bar = frac, w = w, col = col } end
local function blank() R({}) end
local function para(s, fg, bg, indent)
  indent = indent or 0
  for _, l in ipairs(wrap(s, W - indent)) do R({ T(string.rep(" ", indent) .. l, fg) }, nil, bg) end
end
local function header(s) R({ T(padr(" " .. s, W), colors.yellow, colors.gray) }) end
local function button(label, bg, fn) R({ T(padr(" " .. label, W), colors.black, bg) }, fn, bg) end

local function drawList(y0, y1)
  local k = pageKey()
  local h = y1 - y0 + 1
  local maxScroll = math.max(0, #rows - h)
  local sc = math.max(0, math.min(App.scroll[k] or 0, maxScroll))
  -- klavye imleci gorunur kalsin
  if App.cursor then
    App.cursor = math.max(1, math.min(App.cursor, #rows))
    if App.cursor <= sc then sc = App.cursor - 1 elseif App.cursor > sc + h then sc = App.cursor - h end
  end
  App.scroll[k] = sc
  for i = 1, h do
    local y = y0 + i - 1
    local r = rows[sc + i]
    fillLine(y, r and r.bg or colors.black)
    if r then
      local x = 1
      for _, s in ipairs(r.segs) do
        if s.bar then
          bar(x, y, s.w, s.bar, s.col)
          x = x + s.w
        else
          text(x, y, s.t, s.fg, s.bg or r.bg)
          x = x + #tostring(s.t)
        end
      end
      if App.cursor == sc + i then
        text(W, y, "<", colors.black, colors.white)
      end
      if r.fn then buttons[#buttons + 1] = { x1 = 1, x2 = W, y = y, fn = r.fn } end
    end
  end
  -- kaydirma gostergesi
  if maxScroll > 0 then
    local pos = math.floor(sc / maxScroll * (h - 1) + 0.5)
    text(W, y0 + pos, " ", colors.white, colors.lightGray)
  end
end

local function scrollBy(n)
  local k = pageKey()
  App.scroll[k] = math.max(0, (App.scroll[k] or 0) + n)
end

local function moveCursor(d)
  local idx = {}
  for i, r in ipairs(rows) do if r.fn then idx[#idx + 1] = i end end
  if #idx == 0 then scrollBy(d); return end
  local cur = App.cursor
  if not cur then App.cursor = (d > 0) and idx[1] or idx[#idx]; return end
  if d > 0 then
    for _, i in ipairs(idx) do if i > cur then App.cursor = i; return end end
  else
    for j = #idx, 1, -1 do if idx[j] < cur then App.cursor = idx[j]; return end end
  end
end

---------------------------------------------------------------- harita yardimcilari
local function turtlePos(id)
  local s = S()
  local t = s and s.byId[id]
  return t and t.pos
end

local function teamLeader(team)
  local s = S()
  if not (s and team) then return nil end
  for _, m in ipairs(team.members or {}) do
    if m.slot == "leader" and s.byId[m.id] and s.byId[m.id].pos then return m.id end
  end
  for _, m in ipairs(team.members or {}) do
    if s.byId[m.id] and s.byId[m.id].pos then return m.id end
  end
end

local function mapBase()
  local s = S()
  if M.follow == "turtle" and M.target and turtlePos(M.target) then return turtlePos(M.target) end
  if M.follow == "me" and M.me then return M.me end
  if M.follow == "pin" and M.pin then return M.pin end
  if s then
    for _, t in ipairs(s.teams) do
      if not t.parent then
        local id = teamLeader(t)
        if id then return turtlePos(id) end
      end
    end
    for _, t in ipairs(s.turtles) do if t.pos then return t.pos end end
    for _, o in ipairs(s.outposts) do if o.pos then return o.pos end end
  end
  return M.me or { x = 0, y = 64, z = 0 }
end

local MAP_Y0 = 3
local function mapArea() return W, H - 4 end   -- satir 3..H-2 harita, H-1 bilgi, H dugmeler

local function mapView()
  local b = mapBase()
  local w, h = mapArea()
  local cx, cz, y = b.x + M.panX, b.z + M.panZ, b.y + M.dy
  return { cx = cx, cz = cz, y = y, w = w, h = h, s = M.s,
    x0 = cx - math.floor(w / 2) * M.s, z0 = cz - math.floor(h / 2) * M.s }
end

local function viewKey(v) return table.concat({ v.cx, v.cz, v.y, v.w, v.h, v.s }, ",") end

local function showOnMap(how, arg)
  App.screen, App.tab, App.stack, App.cursor = "hive", "harita", {}, nil
  M.panX, M.panZ, M.dy = 0, 0, 0
  if how == "turtle" then M.follow, M.target = "turtle", arg
  elseif how == "pin" then M.follow, M.pin = "pin", arg
  elseif how == "me" then M.follow = "me" end
end

---------------------------------------------------------------- sayfalar
local function memberRow(t, slot)
  local s = S()
  local m = s and s.byId[t.id] or t
  local ch = m.char or "?"
  local col, st
  if not m.online then
    col, st = colors.red, m.seenAgo and ("KAYIP " .. dur(m.seenAgo)) or "hic baglanmadi"
  elseif m.full then
    col, st = colors.orange, "envanter dolu"
  else
    col, st = m.busy and colors.yellow or colors.white, AGENT_TR[m.state] or tostring(m.state)
  end
  local head = ("%s#%-4d"):format(ch, m.id)
  local f = (m.fuel or 0) / math.max(1, m.fuelCap or 5000)
  R({ T(head, col), B(f, 4, fuelColor(f)), T(" " .. fit(st, W - #head - 5), col) }, function() push({ kind = "turtle", id = m.id }) end)
end

local function alertRow(a)
  local bg = a.acked and colors.gray or SEV_COLOR[a.sev] or colors.gray
  local lines = wrap(a.text, W - 2)
  for i = 1, math.min(2, #lines) do
    R({ T(padr((i == 1 and "! " or "  ") .. lines[i], W), colors.black, bg) }, function() push({ kind = "alert", key = a.key }) end, bg)
  end
end

local function teamSummary(t)
  local stc = STATE_COLOR[t.state] or colors.lightGray
  local st = " " .. stateText(t) .. " "
  local name = fit(t.name, W - #st - 6)
  local fn = function() push({ kind = "team", name = t.name }) end
  local tag = (KIND_TR[t.kind] or "?")
  local alertMark = t.alert and "!" or " "
  R({ T(alertMark, colors.black, t.alert and SEV_COLOR[t.alert] or nil), T(name .. " ", colors.white), T(tag, colors.lightGray),
    T(string.rep(" ", math.max(1, W - 1 - #name - 1 - #tag - #st))), T(st, colors.black, stc) }, fn)
  local msg = t.msg or ""
  if t.state == "recalling" and t.returnWhy then msg = "Donus: " .. t.returnWhy end
  R({ T(" " .. fit(msg, W - 1), colors.lightGray) }, fn)
  local pct = ("%3d%%"):format(math.floor((t.prog or 0) * 100 + 0.5))
  R({ T(" Rota ", colors.lightGray), B(t.prog, W - 11, colors.lime), T(pct, colors.white) }, fn)
  local on = ("%d/%d"):format(t.on or 0, t.tot or 0)
  local segs = { T(" " .. on .. " ", (t.on or 0) < (t.tot or 0) and colors.red or colors.lightGray) }
  if t.minFuel then segs[#segs + 1] = T("yakit " .. num(t.minFuel) .. " ", t.minFuel < 500 and colors.red or colors.lightGray) end
  if t.auto then segs[#segs + 1] = T("OTO", colors.lime) end
  if t.autoY then segs[#segs + 1] = T(" y" .. t.autoY, colors.gray) end
  R(segs, fn)
  blank()
end

local function pageTeams()
  local s = S()
  local n = 0
  for _, t in ipairs(s.teams) do
    if not t.parent then n = n + 1; teamSummary(t) end
  end
  if n == 0 then
    para("Henuz ekip yok. Kontrolcunun panelinden ya da terminalinden ekip kurun.", colors.gray)
  end
  -- ekipsiz turtle'lar
  local free = 0
  for _, t in ipairs(s.turtles) do if not t.unit then free = free + 1 end end
  if free > 0 then R({ T(" " .. free .. " turtle bosta (LISTE)", colors.gray) }, function() App.tab = "liste" end) end
end

local function pageTeam(name)
  local s = S()
  local t = s.byTeam[name]
  if not t then para("Ekip bulunamadi: " .. tostring(name), colors.red); return end
  R({ T(" " .. (KIND_TR[t.kind] or "?"), colors.lightGray), T(t.outpost and ("  karakol: " .. t.outpost) or "  karakol yok", colors.gray) })
  local st = " " .. stateText(t) .. " "
  R({ T(st, colors.black, STATE_COLOR[t.state] or colors.lightGray),
    T(t.auto and " OTOMATIK KAZI" or (t.parent and (" suru: " .. t.parent) or " otomatik kapali"), t.auto and colors.lime or colors.gray) })
  if t.stateAge then R({ T(" " .. dur(t.stateAge) .. "'dir bu durumda", colors.gray) }) end
  local msg = t.msg or ""
  if t.state == "recalling" and t.returnWhy then msg = "Donus sebebi: " .. t.returnWhy end
  if msg ~= "" then para(msg, colors.lightGray, nil, 1) end
  if t.autoY then
    R({ T((" Kat y=%d %s (%s/4)"):format(t.autoY, DIR_NAME_TR[t.autoDir] or tostring(t.autoDir or "?"), tostring(t.autoIdx or "?")), colors.white) })
    R({ T((" %d rota bitti"):format(t.routes or 0), colors.lightGray) })
  end
  local pct = ("%3d%%"):format(math.floor((t.prog or 0) * 100 + 0.5))
  R({ T(" Rota ", colors.lightGray), B(t.prog, W - 11, colors.lime), T(pct, colors.white) })
  R({ T((" Ekip %d/%d cevrimici"):format(t.on or 0, t.tot or 0), (t.on or 0) < (t.tot or 0) and colors.red or colors.lightGray) })
  if t.minFuel then R({ T(" En dusuk yakit " .. num(t.minFuel), t.minFuel < 500 and colors.red or colors.lightGray) }) end
  if t.tripAge then R({ T((" Sefer %s, %s blok"):format(dur(t.tripAge), num(t.tripMined)), colors.lightGray) }) end
  local leader = teamLeader(t)
  if leader then button("HARITADA GOSTER", colors.cyan, function() showOnMap("turtle", leader) end) end
  -- uyarilar
  local any = false
  for _, a in ipairs(s.alerts) do
    if a.ent == name and not a.acked and a.sev ~= "info" then
      if not any then header("UYARILAR"); any = true end
      alertRow(a)
    end
  end
  -- turtle'lar
  header("TURTLE'LAR")
  if #t.members == 0 then R({ T(" (bos ekip)", colors.gray) }) end
  local group
  for _, m in ipairs(t.members) do
    if m.group and m.group ~= group then
      group = m.group
      local g = s.byTeam[group]
      R({ T(" " .. group .. " ", colors.cyan), T(g and stateText(g) or "", g and STATE_COLOR[g.state] or colors.gray) },
        function() push({ kind = "team", name = group }) end)
    end
    memberRow(m, m.slot)
  end
end

local function pageTurtle(id)
  local s = S()
  local m = s.byId[id]
  if not m then para("Turtle bulunamadi: #" .. tostring(id), colors.red); return end
  R({ T((" %s %s"):format(tostring(m.kind or "?"), m.label and ("'" .. m.label .. "'") or ""), colors.lightGray) })
  if m.unit then
    R({ T(" " .. m.unit .. " / " .. (SLOT_TR[m.slot] or m.slot or "?"), colors.cyan) },
      function() push({ kind = "team", name = m.top or m.unit }) end)
  else
    R({ T(" (bosta, ekipte degil)", colors.gray) })
  end
  if m.online then
    R({ T(" Cevrimici", colors.lime), T(" - " .. (AGENT_TR[m.state] or tostring(m.state)), colors.white) })
  else
    R({ T(" CEVRIMDISI", colors.red), T(m.seenAgo and (" " .. dur(m.seenAgo) .. " once") or " (hic)", colors.red) })
  end
  R({ T(" Konum ", colors.lightGray), T(key(m.pos), colors.white), T(m.dir and (" " .. (DIR_TR[m.dir % 4] or "")) or "", colors.gray) })
  local f = (m.fuel or 0) / math.max(1, m.fuelCap or 5000)
  R({ T(" Yakit ", colors.lightGray), B(f, 8, fuelColor(f)), T(" " .. num(m.fuel or 0), colors.white) })
  R({ T((" Komur %s  bos slot %s"):format(tostring(m.fuelItems or 0), tostring(m.free or "?")), colors.lightGray) })
  if m.full then R({ T(" ENVANTER DOLU", colors.orange) }) end
  if m.op then R({ T((" Is: %s (%s)"):format(AGENT_TR[m.op] or m.op, dur(m.opAge)), colors.yellow) }) end
  if m.lastOk ~= nil then
    R({ T(" Son is: ", colors.lightGray), T(m.lastOk and "basarili" or ("basarisiz: " .. tostring(m.lastWhy)), m.lastOk and colors.lime or colors.orange) })
  end
  if (m.failStreak or 0) >= 2 then
    para(("Art arda %d basarisiz: %s"):format(m.failStreak, tostring(m.failWhy)), colors.orange, nil, 1)
  end
  if m.movedAgo and m.movedAgo > 60 and m.online then
    R({ T(" " .. dur(m.movedAgo) .. "'dir kipirdamadi", colors.gray) })
  end
  local a = m.acc or {}
  R({ T((" Toplam %s blok, %s cevher"):format(num(a.mined), num(a.ores)), colors.lightGray) })
  R({ T((" %s damar, %s yol"):format(num(a.veins), num(a.dist)), colors.lightGray) })
  if (a.fed or 0) > 0 or (a.dep or 0) > 0 then
    R({ T((" %s komur verdi, %s birakti"):format(num(a.fed), num(a.dep)), colors.lightGray) })
  end
  if m.pos then button("HARITADA GOSTER", colors.cyan, function() showOnMap("turtle", m.id) end) end
  local any = false
  for _, al in ipairs(s.alerts) do
    if al.mid == id and not al.acked then
      if not any then header("UYARILAR"); any = true end
      alertRow(al)
    end
  end
end

local function pageTurtles()
  local s = S()
  local on, full = 0, 0
  for _, t in ipairs(s.turtles) do
    if t.online then on = on + 1 end
  end
  R({ T((" %d turtle, %d cevrimici"):format(#s.turtles, on), on < #s.turtles and colors.orange or colors.lightGray) })
  if #s.turtles == 0 then para("Henuz turtle yok.", colors.gray) end
  local lastTop = false
  -- once ekip sirasina gore, sonra bostakiler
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
      header(tp and tp or "BOSTA")
    end
    memberRow(t)
  end
end

local function pageAlerts()
  local s = S()
  local n = 0
  for _, a in ipairs(s.alerts) do
    n = n + 1
    alertRow(a)
  end
  if n == 0 then
    R({ T(" Uyari yok, her sey yolunda.", colors.lime) })
  end
  -- karakollar
  if #s.outposts > 0 then
    header("KARAKOLLAR")
    for _, o in ipairs(s.outposts) do
      local col = (o.server and not o.online) and colors.red or (o.warn and colors.orange or colors.white)
      R({ T(" K " .. fit(o.name, 10), col), T(" " .. key(o.pos), colors.gray) }, o.pos and function() showOnMap("pin", o.pos) end)
      if o.server and not o.online then R({ T("   sunucu cevrimdisi", colors.red) }) end
      if o.warn then para(o.warn, colors.orange, nil, 3) end
    end
  end
end

local function pageAlert(k)
  local s = S()
  local a = s.alertByKey[k]
  if not a then para("Bu uyari kapandi (sorun cozuldu).", colors.lime); return end
  R({ T(" " .. (SEV_TR[a.sev] or a.sev) .. " ", colors.black, SEV_COLOR[a.sev]), T(" " .. dur(a.age) .. "'dir", colors.lightGray) })
  para(a.text, colors.white, nil, 1)
  if a.hint then
    blank()
    para("Ne yapmali: " .. a.hint, colors.lightGray, nil, 1)
  end
  if a.acked then R({ T(" (kontrolcude gizlenmis)", colors.gray) }) end
  blank()
  local pos = a.pos
  if a.mid then
    local m = s.byId[a.mid]
    if m then
      button("TURTLE #" .. a.mid, colors.lightBlue, function() push({ kind = "turtle", id = a.mid }) end)
      if m.pos then button("HARITADA GOSTER", colors.cyan, function() showOnMap("turtle", a.mid) end) end
      pos = nil
    end
  end
  if pos then button("HARITADA GOSTER " .. key(pos), colors.cyan, function() showOnMap("pin", pos) end) end
  if a.ent and s.byTeam[a.ent] then
    button("EKIP: " .. a.ent, colors.lightBlue, function() push({ kind = "team", name = a.ent }) end)
  end
end

---------------------------------------------------------------- harita sayfasi
local function blitRow(y, t, f, b)
  term.setCursorPos(1, y)
  term.blit(t, f, b)
end

local function drawMapPage()
  local v = mapView()
  local w, h = v.w, v.h
  local have = Net.map
  local empty = string.rep(" ", w)
  local emptyF, emptyB = string.rep("0", w), string.rep("f", w)
  -- eldeki kesiti (henuz yenisi gelmediyse) kaydirarak ciz
  local dc, dr
  if have and have.s == v.s and have.y == v.y and have.w == w and have.h == h then
    local ddx, ddz = v.x0 - have.x0, v.z0 - have.z0
    if ddx % v.s == 0 and ddz % v.s == 0 then dc, dr = ddx / v.s, ddz / v.s end
  end
  for r = 1, h do
    local y = MAP_Y0 + r - 1
    local src = dc and have.rows[r + dr]
    if src then
      local a, bb = 1 + dc, w + dc
      local function cut(s, pad)
        local lo, hi = math.max(1, a), math.min(w, bb)
        local mid = (lo <= hi) and s:sub(lo, hi) or ""
        local left = string.rep(pad, math.max(0, math.min(w, 1 - a)))
        local out = left .. mid
        return out .. string.rep(pad, w - #out)
      end
      blitRow(y, cut(src[1], " "), cut(src[2], "0"), cut(src[3], "f"))
    else
      blitRow(y, empty, emptyF, emptyB)
    end
  end
  -- istemci tarafi isaretler: ben (GPS), secili turtle
  local function cellOf(p)
    local col, row = math.floor((p.x - v.x0) / v.s), math.floor((p.z - v.z0) / v.s)
    if col < 0 or col >= w or row < 0 or row >= h then return nil end
    return col + 1, MAP_Y0 + row
  end
  if M.me then
    local x, y = cellOf(M.me)
    if x then text(x, y, "\2", colors.magenta, math.abs(M.me.y - v.y) <= 2 and colors.white or colors.black) end
  end
  if M.follow == "turtle" and M.target then
    local s = S()
    local t = s and s.byId[M.target]
    if t and t.pos and t.pos.y == v.y then
      local x, y = cellOf(t.pos)
      if x and (os.clock() * 2) % 2 < 1.2 then text(x, y, t.char or "?", colors.black, colors.white) end
    end
  end
  if M.follow == "pin" and M.pin and M.pin.y == v.y then
    local x, y = cellOf(M.pin)
    if x then text(x, y, "X", colors.white, colors.red) end
  end
  -- dokunma alani (harita) - mouse_up ile islenir
  App.mapRect = { x1 = 1, y1 = MAP_Y0, x2 = w, y2 = MAP_Y0 + h - 1, v = v }

  -- bilgi satiri
  local iy = H - 1
  fillLine(iy, colors.black)
  local info, col = nil, colors.lightGray
  local c = Net.cell
  if c and now() - c.at < 6 then
    info, col = ("%d,%d,%d %s"):format(c.x, c.y, c.z, c.name and short(c.name) or "bilinmiyor"), colors.white
  elseif M.follow == "turtle" and M.target then
    local s = S()
    local t = s and s.byId[M.target]
    if t then
      info = ("#%d %s %s"):format(t.id, t.unit and (t.unit .. "/" .. (SLOT_TR[t.slot] or t.slot or "?")) or "bosta",
        t.online and (AGENT_TR[t.state] or tostring(t.state)) or "KAYIP")
      col = t.online and colors.yellow or colors.red
      buttons[#buttons + 1] = { x1 = 1, x2 = W, y = iy, fn = function() push({ kind = "turtle", id = t.id }) end }
    end
  elseif M.follow == "me" then
    info = M.me and ("Ben: " .. key(M.me)) or "Ben: GPS yok!"
    col = M.me and colors.magenta or colors.red
  elseif M.follow == "pin" and M.pin then
    info = "Nokta: " .. key(M.pin)
  end
  info = info or ("Merkez " .. v.cx .. "," .. v.y .. "," .. v.cz)
  text(1, iy, fit(info, W), col)

  -- dugmeler
  local by = H
  fillLine(by, colors.gray)
  local x = 1
  x = btn(x, by, "-", colors.lightGray, colors.black, function() M.dy = M.dy - 1 end) + 0
  local yl = ("y%d"):format(v.y)
  text(x, by, yl, M.dy ~= 0 and colors.yellow or colors.white, colors.gray); x = x + #yl
  x = btn(x, by, "+", colors.lightGray, colors.black, function() M.dy = M.dy + 1 end) + 1
  x = btn(x, by, "x" .. M.s, colors.lightGray, colors.black, function()
    M.s = (M.s == 1 and 2) or (M.s == 2 and 4) or 1
  end) + 1
  x = btn(x, by, "ORT", colors.lightGray, colors.black, function() M.panX, M.panZ, M.dy = 0, 0, 0 end) + 1
  x = btn(x, by, "BEN", M.follow == "me" and colors.magenta or colors.lightGray, colors.black, function()
    M.follow, M.panX, M.panZ, M.dy = "me", 0, 0, 0
  end) + 1
  if x + 2 <= W then
    btn(x, by, "T>", colors.lightGray, colors.black, function()
      -- takip edilecek sonraki turtle (cevrimici olanlar arasinda)
      local s = S()
      if not s then return end
      local ids = {}
      for _, t in ipairs(s.turtles) do if t.pos then ids[#ids + 1] = t.id end end
      if #ids == 0 then return end
      local nxt = ids[1]
      for i, id in ipairs(ids) do if id == M.target and ids[i + 1] then nxt = ids[i + 1] end end
      M.follow, M.target, M.panX, M.panZ, M.dy = "turtle", nxt, 0, 0, 0
    end)
  end
end

-- Haritada bir hucreye dokunuldu
local function mapTap(sx, sy)
  local R0 = App.mapRect
  if not R0 then return end
  local v = R0.v
  local col, row = sx - 1, sy - R0.y1
  local bx, bz = v.x0 + col * v.s, v.z0 + row * v.s
  -- hucrede turtle var mi? (once ayni kat, sonra yakin katlar)
  local s = S()
  local best, bestDy
  if s then
    for _, t in ipairs(s.turtles) do
      local p = t.pos
      if p and p.x >= bx and p.x < bx + v.s and p.z >= bz and p.z < bz + v.s and math.abs(p.y - v.y) <= 3 then
        local d = math.abs(p.y - v.y)
        if not bestDy or d < bestDy then best, bestDy = t, d end
      end
    end
  end
  if best then
    if M.follow == "turtle" and M.target == best.id then
      push({ kind = "turtle", id = best.id })
    else
      M.follow, M.target, M.panX, M.panZ = "turtle", best.id, 0, 0
      M.dy = best.pos.y - (mapBase().y)
      Net.cell = nil
    end
    return
  end
  ask({ t = "v_cell", x = bx, y = v.y, z = bz })
end

---------------------------------------------------------------- depo
local Store = { replies = {}, sentAt = 0 }

local function storageRefresh()
  Store.replies, Store.sentAt = {}, now()
  rednet.broadcast("ping", STORAGE_PROTO)
end

local function pageStorage()
  local ids = {}
  for id in pairs(Store.replies) do ids[#ids + 1] = id end
  table.sort(ids)
  if #ids == 0 then
    if now() - Store.sentAt < 3 then R({ T(" Soruluyor...", colors.yellow) })
    else para("Cevap yok. Depo sunucusu (storage_server.lua) acik ve menzilde mi?", colors.red, nil, 1) end
  end
  for _, id in ipairs(ids) do
    header("Depo sunucusu #" .. id)
    for _, st in ipairs(Store.replies[id]) do
      local v = tonumber(st.value) or 0
      local col = v >= 90 and colors.red or (v >= 70 and colors.orange or colors.lime)
      local name = padr(" " .. tostring(st.name), 10)
      R({ T(name, colors.white), B(v / 100, W - 16, col), T(("%4d%%"):format(v), colors.white) })
    end
  end
  blank()
  button("YENILE", colors.lightGray, storageRefresh)
end

---------------------------------------------------------------- ana cizim
local TABS = {
  { id = "ekip", label = "EKIP" },
  { id = "harita", label = "HARITA" },
  { id = "liste", label = "LISTE" },
  { id = "uyari", label = "!" },
}

local function drawHeader(title)
  fillLine(1, colors.gray)
  local x = 1
  if App.screen ~= "home" then x = btn(1, 1, "<", colors.lightGray, colors.black, back) + 1 end
  local st, stc
  if App.screen == "hive" or App.screen == "home" then
    if connected() then
      local age = now() - Net.statusAt
      st, stc = age > 2 * REFRESH + 1 and dur(age) or "BAGLI", age > 2 * REFRESH + 1 and colors.orange or colors.lime
    elseif Net.ctl then st, stc = "KOPUK", colors.red
    else st, stc = "ARIYOR", colors.orange end
  end
  text(x, 1, fit(title, W - x - (st and #st + 1 or 0)), colors.yellow, colors.gray)
  if st then text(W - #st + 1, 1, st, stc, colors.gray) end
end

local function drawTabs()
  fillLine(2, colors.gray)
  local s = S()
  local x = 1
  for _, tb in ipairs(TABS) do
    local label = tb.label
    local bg = (App.tab == tb.id and #App.stack == 0) and colors.white or colors.lightGray
    local fg = colors.black
    if tb.id == "uyari" then
      local n, worst = 0, nil
      for _, a in ipairs(s and s.alerts or {}) do
        if not a.acked and a.sev ~= "info" then
          n = n + 1
          if not worst or SEV_N[a.sev] > SEV_N[worst] then worst = a.sev end
        end
      end
      label = n > 0 and ("!" .. n) or "ok"
      if n > 0 and App.tab ~= "uyari" then bg = SEV_COLOR[worst] end
      if n == 0 and App.tab ~= "uyari" then fg = colors.green end
    end
    x = btn(x, 2, " " .. label .. " ", bg, fg, function() App.tab, App.stack, App.cursor = tb.id, {}, nil end)
    if x > W then break end
  end
end

local function drawHome()
  term.setBackgroundColor(colors.black)
  term.clear()
  drawHeader("CEP BILGISAYARI")
  local y = 3
  local function big(label, sub, bg, fn, subCol)
    fillLine(y, bg); text(2, y, label, colors.black, bg)
    buttons[#buttons + 1] = { x1 = 1, x2 = W, y = y, fn = fn }
    fillLine(y + 1, bg); text(2, y + 1, fit(sub, W - 2), subCol or colors.gray, bg)
    buttons[#buttons + 1] = { x1 = 1, x2 = W, y = y + 1, fn = fn }
    y = y + 3
  end
  local sub, subCol = "kontrolcu araniyor...", colors.gray
  local s = S()
  if s and connected() then
    local on, n = 0, 0
    for _, t in ipairs(s.turtles) do if t.online then on = on + 1 end end
    for _, a in ipairs(s.alerts) do if not a.acked and a.sev ~= "info" then n = n + 1 end end
    sub = ("%d/%d turtle, %s"):format(on, #s.turtles, n > 0 and (n .. " uyari") or "sorun yok")
    subCol = n > 0 and colors.red or colors.black
  elseif Net.ctl then sub, subCol = "kontrolcu #" .. Net.ctl .. " cevap vermiyor", colors.red end
  big("1 MADENCI TAKIP", sub, colors.lime, function() App.screen, App.stack = "hive", {} end, subCol)
  big("2 DEPO DURUMU", "doluluk", colors.lightBlue, function() App.screen = "storage"; storageRefresh() end, colors.black)
  big("Q CIKIS", "", colors.lightGray, function() App.running = false end)
  text(1, H, fit("Madenci takip salt okunur.", W), colors.gray)
end

local function draw()
  buttons = {}
  App.mapRect = nil
  term.setCursorBlink(false)
  if App.screen == "home" then drawHome(); return end
  term.setBackgroundColor(colors.black)
  term.clear()
  rows = {}
  if App.screen == "storage" then
    drawHeader("DEPO DURUMU")
    pageStorage()
    drawList(2, H)
    return
  end
  -- madenci takip
  local p = top()
  local title = "MADENCILER"
  if p then
    title = (p.kind == "team" and p.name) or (p.kind == "turtle" and ("Turtle #" .. p.id)) or "Uyari"
  end
  drawHeader(title)
  drawTabs()
  local s = S()
  if not s then
    rows = {}
    if Net.ctl then para("Kontrolcu #" .. Net.ctl .. " bulundu, veri bekleniyor...", colors.yellow, nil, 1)
    else
      para("Kontrolcu araniyor...", colors.yellow, nil, 1)
      blank()
      para("Kontrolcu acik mi, menzilde mi? Uzak mesafe icin pocket'a ender modem takin. Kontrolcude hivemind guncel olmali (lib/viewsrv.lua).", colors.gray, nil, 1)
    end
    drawList(3, H)
    return
  end
  if p then
    if p.kind == "team" then pageTeam(p.name)
    elseif p.kind == "turtle" then pageTurtle(p.id)
    elseif p.kind == "alert" then pageAlert(p.key) end
    drawList(3, H)
  elseif App.tab == "harita" then
    drawMapPage()
  else
    if App.tab == "ekip" then pageTeams()
    elseif App.tab == "liste" then pageTurtles()
    elseif App.tab == "uyari" then pageAlerts() end
    drawList(3, H)
  end
end

---------------------------------------------------------------- periyodik isler
local function tick()
  local t = now()
  if not connected() then
    if Net.ctl and t - Net.lastReply > 2 * LOST_AFTER then Net.ctl = nil end
    if t - Net.lastHello >= 3 then
      Net.lastHello = t
      rednet.broadcast({ t = "v_hello" }, VIEW_PROTO)
    end
  end
  if not Net.ctl then return end
  if App.screen ~= "storage" and t - Net.statusSent >= REFRESH then
    Net.statusSent = t
    ask({ t = "v_status" })
  end
  if App.screen == "hive" and App.tab == "harita" and #App.stack == 0 and Net.status then
    local v = mapView()
    local k = viewKey(v)
    local pendingOld = Net.mapPending and t - Net.mapSent > 3
    if (not Net.mapPending or pendingOld) and (k ~= Net.mapSentKey or t - Net.mapSent >= REFRESH) then
      Net.mapSent, Net.mapSentKey = t, k
      Net.mapPending = ask({ t = "v_map", cx = v.cx, cz = v.cz, y = v.y, w = v.w, h = v.h, s = v.s })
    end
  end
end

---------------------------------------------------------------- olaylar
local function onKey(k)
  local onMap = App.screen == "hive" and App.tab == "harita" and #App.stack == 0
  if k == keys.backspace then back(); return end
  if App.screen == "hive" and k == keys.tab then
    for i, tb in ipairs(TABS) do
      if tb.id == App.tab then App.tab = TABS[i % #TABS + 1].id; break end
    end
    App.stack, App.cursor = {}, nil
    return
  end
  if onMap then
    local step = math.max(1, math.floor(W / 4)) * M.s
    if k == keys.left then M.panX = M.panX - step
    elseif k == keys.right then M.panX = M.panX + step
    elseif k == keys.up then M.panZ = M.panZ - step
    elseif k == keys.down then M.panZ = M.panZ + step end
    return
  end
  if k == keys.up then moveCursor(-1)
  elseif k == keys.down then moveCursor(1)
  elseif k == keys.pageUp then scrollBy(-(H - 3))
  elseif k == keys.pageDown then scrollBy(H - 3)
  elseif (k == keys.enter or k == keys.numPadEnter) and App.cursor then
    local r = rows[App.cursor]
    if r and r.fn then r.fn() end
  end
end

local function onChar(c)
  if App.screen == "home" then
    if c == "1" then App.screen, App.stack = "hive", {}
    elseif c == "2" then App.screen = "storage"; storageRefresh()
    elseif c == "q" then App.running = false end
    return
  end
  if App.screen == "storage" then
    if c == "r" then storageRefresh() end
    return
  end
  if c >= "1" and c <= "4" and App.screen == "hive" then
    App.tab, App.stack, App.cursor = TABS[tonumber(c)].id, {}, nil
    return
  end
  if App.tab == "harita" and #App.stack == 0 then
    if c == "+" or c == "=" then M.dy = M.dy + 1
    elseif c == "-" then M.dy = M.dy - 1
    elseif c == "z" then M.s = (M.s == 1 and 2) or (M.s == 2 and 4) or 1
    elseif c == "o" then M.panX, M.panZ, M.dy = 0, 0, 0
    elseif c == "b" then M.follow, M.panX, M.panZ, M.dy = "me", 0, 0, 0 end
  end
end

local function hit(x, y)
  for i = #buttons, 1, -1 do
    local b = buttons[i]
    if b.y == y and x >= b.x1 and x <= b.x2 then return b end
  end
end

local function inMap(x, y)
  local r = App.mapRect
  return r and x >= r.x1 and x <= r.x2 and y >= r.y1 and y <= r.y2
end

local function handle(ev)
  local e = ev[1]
  if e == "rednet_message" then
    if ev[4] == VIEW_PROTO then return onNet(ev[2], ev[3]) end
    if ev[4] == STORAGE_PROTO and type(ev[3]) == "table" then
      Store.replies[ev[2]] = ev[3]
      return App.screen == "storage"
    end
    return false
  elseif e == "mouse_click" then
    local x, y = ev[3], ev[4]
    App.cursor = nil
    if inMap(x, y) then M.press, M.dragged = { x = x, y = y }, false; return false end
    local b = hit(x, y)
    if b and b.fn then b.fn() end
  elseif e == "mouse_drag" then
    local x, y = ev[3], ev[4]
    if M.press then
      local dx, dy = x - M.press.x, y - M.press.y
      if dx ~= 0 or dy ~= 0 then
        M.panX, M.panZ = M.panX - dx * M.s, M.panZ - dy * M.s
        M.press, M.dragged = { x = x, y = y }, true
      end
    else
      -- listelerde surukleyerek kaydirma
      App.dragY = App.dragY or y
      if y ~= App.dragY then scrollBy(App.dragY - y); App.dragY = y end
    end
  elseif e == "mouse_up" then
    local x, y = ev[3], ev[4]
    App.dragY = nil
    if M.press then
      local tap = not M.dragged
      M.press = nil
      if tap and inMap(x, y) then mapTap(x, y) end
    end
  elseif e == "mouse_scroll" then
    if App.screen == "hive" and App.tab == "harita" and #App.stack == 0 then
      M.dy = M.dy - ev[2]
    else
      scrollBy(ev[2])
    end
  elseif e == "key" then
    onKey(ev[2])
  elseif e == "char" then
    onChar(ev[2])
  elseif e == "term_resize" then
    W, H = term.getSize()
  end
  return true
end

---------------------------------------------------------------- calistir
local function mainLoop()
  local timer = os.startTimer(0)
  draw()
  while App.running do
    local ev = table.pack(os.pullEvent())
    local redraw = true
    if ev[1] == "timer" and ev[2] == timer then
      tick()
      timer = os.startTimer(0.5)
    elseif ev[1] == "pocket_gps" then
      redraw = App.screen == "hive" and App.tab == "harita"
    else
      redraw = handle(ev)
      tick()   -- gorunum degistiyse (kaydirma vb.) hemen yeni harita iste
    end
    if redraw ~= false then draw() end
  end
end

-- GPS ayri gorevde: gps.locate beklerken diger olaylari yutmasin
local function gpsLoop()
  while true do
    local x, y, z = gps.locate(1)
    if x then
      M.me = { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
      os.queueEvent("pocket_gps")
    end
    os.sleep(3)
  end
end

if not openModems() then
  printError("Modem yok! Pocket'a kablosuz ya da ender modem takin.")
  return
end

parallel.waitForAny(mainLoop, gpsLoop)

term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
