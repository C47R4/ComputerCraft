-- Cep bilgisayari (pocket computer) uygulamasi
--
--   HARITA        : kus bakisi harita. Haritanin kopyasi cep bilgisayarinin kendi diskinde
--                   (/pmap) tutulur ve kontrolcuden surekli guncellenir (sadece degisen parcalar).
--                   Kontrolcu menzil disindayken de son haliyle calisir. Seni (GPS) gosterir,
--                   secilen turtle'a / noktaya yol tarifi verir.
--   MADENCI TAKIP : ekiplerin, turtle'larin ve uyarilarin durumu; "haritada goster" ile haritaya gecer.
--   DEPO DURUMU   : storage_server.lua'dan doluluk bilgisi.
--   DRONE         : kargo dronu kumandasi (drone/drone.lua, "kargo_drone" protokolu). Sade panel:
--                   CAGIR (konumuma / pesime), EVE GONDER, KALK/IN, ACIL; "..." altinda elle
--                   kumanda ve ayarlar. Kisayollar dugmelerde yazar, sadece gorunen dugmeler icin.
--
-- Her bolum tek basina calisir: madenci kontrolcusu (hivemind) olmasa da harita, depo ve drone
-- kullanilir; kontrolcu bulunamazsa madenci takip "kontrolcu yok" der, uygulama beklemez.
--
-- Madenci tarafi SALT OKUNUR: kontrolcuyle sadece ayri bir protokolde ("hivemind_view") konusur ve
-- sadece soru sorar. Turtle'lara hicbir mesaj gondermez, kontrolcuye komut veremez.
--
-- Dokunmatik (gelismis pocket) ya da klavyeyle kullanilir:
--   Backspace geri | Tab sekme | yukari/asagi sec | Enter ac
--   haritada: oklar kaydir, +/- kat, z olcek, b beni ortala, h hedef sec, y yol tarifi, k yeni konum
--   KONUMLAR: isim + renk + koordinatla kayitli noktalar (/waypoints.db). HEDEF sayfasindan ya da
--   haritada dokunulan hucrenin "+KONUM" dugmesinden eklenir; hedef secilip yol tarifi alinir.
-- Kontrolcude hivemind'in bu ozelligi bilen surumu (lib/viewsrv.lua, surum 2) calismali.

local VIEW_PROTO = "hivemind_view"
local STORAGE_PROTO = "storage_data_ping"
local REFRESH = 2        -- (sn) durum yenileme
local LOST_AFTER = 10    -- (sn) bu kadar cevap gelmezse "baglanti yok"
local MAP_DIR = "/pmap"
local MIN_FREE = 32 * 1024   -- diskte bundan az yer kalinca uzak chunk'lar silinir
local DRONE_PROTO = "kargo_drone"
local DRONE_CFG = "/remote.cfg" -- drone/remote.lua ile ayni dosya (eski kumandanin secimi korunur)
local HELLO_SLOW = 60    -- (sn) kontrolcu bu kadar suredir bulunamiyorsa seyrek ara

local W, H = term.getSize()
local keys = keys or {}
local atan2 = math.atan2 or math.atan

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

---------------------------------------------------------------- yonler
local SECTOR = { "kuzey", "kuzeydogu", "dogu", "guneydogu", "guney", "guneybati", "bati", "kuzeybati" }
local SECTOR_S = { "K", "KD", "D", "GD", "G", "GB", "B", "KB" }
local REL = { "ILERI", "SAG ON", "SAG", "SAG ARKA", "GERI", "SOL ARKA", "SOL", "SOL ON" }

-- Kuzeyden saat yonunde aci (derece). Kuzey = -z, dogu = +x.
local function angleOf(dx, dz)
  return math.deg(atan2(dx, -dz)) % 360
end
local function sectorOf(ang) return math.floor((ang % 360 + 22.5) / 45) % 8 end

-- a'dan b'ye yol bilgisi: yatay mesafe, aci, dikey fark
local function route(a, b)
  if not (a and b) then return nil end
  local dx, dz, dy = b.x - a.x, b.z - a.z, b.y - a.y
  return { dx = dx, dz = dz, dy = dy, dist = math.floor(math.sqrt(dx * dx + dz * dz) + 0.5),
    ang = angleOf(dx, dz) }
end

local function vertText(dy, long)
  if dy == 0 then return long and "ayni seviyede" or "" end
  return math.abs(dy) .. (long and " blok " or " ") .. (dy > 0 and "yukari" or "asagi")
end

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
local DARK = {
  [colors.brown] = true, [colors.blue] = true, [colors.purple] = true, [colors.red] = true,
  [colors.black] = true, [colors.gray] = true, [colors.green] = true, [colors.magenta] = true,
}
local PASSABLE = { air = true, cave_air = true, void_air = true, water = true, lava = true }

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
  ctl = nil, lastReply = 0, lastHello = 0, rid = 0, searchSince = nil, modem = false,
  status = nil, statusAt = 0, statusSent = 0, statusSaved = 0,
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

local function ask(msg)
  if not Net.ctl then return nil end
  Net.rid = Net.rid + 1
  msg.rid = Net.rid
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

local function S() return Net.status end

-- Son durumu diske yaz (menzil disinda / yeniden acilista son bilinen hal gorunsun)
local function saveStatus()
  local s = Net.status
  if not s then return end
  local f = fs.open(fs.combine(MAP_DIR, "status.db"), "w")
  if not f then return end
  f.write(textutils.serialize({ teams = s.teams, turtles = s.turtles, alerts = s.alerts, outposts = s.outposts,
    at = Net.statusAt }))
  f.close()
end

local function loadStatus()
  local p = fs.combine(MAP_DIR, "status.db")
  if not fs.exists(p) then return end
  local f = fs.open(p, "r")
  local d = textutils.unserialize(f.readAll() or "")
  f.close()
  if type(d) ~= "table" or type(d.turtles) ~= "table" then return end
  d.teams, d.alerts, d.outposts = d.teams or {}, d.alerts or {}, d.outposts or {}
  indexStatus(d)
  Net.status, Net.statusAt = d, d.at or 0
end

---------------------------------------------------------------- yerel harita (/pmap)
-- Kontrolcunun haritasinin kopyasi. Her chunk bir dosya: ilk satir damga (kontrolcunun son
-- degisiklik zamani), sonra "y:katman" satirlari. Katman 256 hucrelik RLE: [adet][deger][deger]
-- (33..126 arasi karakterler). Degerler yerel palet numarasi (palette.txt).
local B0, BASE = 33, 94

local function encode(vals)
  local out = {}
  local i = 0
  while i < 256 do
    local v = vals[i] or 0
    local n = 1
    while i + n < 256 and n < BASE and (vals[i + n] or 0) == v do n = n + 1 end
    out[#out + 1] = string.char(B0 + n - 1, B0 + math.floor(v / BASE), B0 + v % BASE)
    i = i + n
  end
  return table.concat(out)
end

local function decode(s)
  local vals, i = {}, 0
  for p = 1, #s - 2, 3 do
    local n = s:byte(p) - B0 + 1
    local v = (s:byte(p + 1) - B0) * BASE + (s:byte(p + 2) - B0)
    if v ~= 0 then for j = i, i + n - 1 do vals[j] = v end end
    i = i + n
  end
  return vals
end

local PM = {
  pal = {}, palIdx = {}, dirtyPal = false,
  chunks = {},      -- k -> { stamp, layers = { [y] = kodlu } }
  count = 0,
  dec = {}, decN = 0,
  styles = {}, stylesAt = 0,
  want = {}, wantN = 0, skip = {},
  pending = nil,    -- { k, at }
  indexNow = 0, indexSent = 0, indexPending = nil,
  diskFull = false, evicted = 0,
}

local function ckey(cx, cz) return cx .. "_" .. cz end
local function kparse(k)
  local a, b = k:match("^(-?%d+)_(-?%d+)$")
  return tonumber(a), tonumber(b)
end

local function palId(name)
  local id = PM.palIdx[name]
  if id then return id end
  if #PM.pal >= BASE * BASE - 1 then return 0 end
  id = #PM.pal + 1
  PM.pal[id], PM.palIdx[name] = name, id
  PM.dirtyPal = true
  return id
end

function PM.load()
  if not fs.exists(MAP_DIR) then fs.makeDir(MAP_DIR) end
  local pf = fs.combine(MAP_DIR, "palette.txt")
  if fs.exists(pf) then
    local f = fs.open(pf, "r")
    local line = f.readLine()
    while line do
      PM.pal[#PM.pal + 1] = line
      PM.palIdx[line] = #PM.pal
      line = f.readLine()
    end
    f.close()
  end
  local sf = fs.combine(MAP_DIR, "styles.db")
  if fs.exists(sf) then
    local f = fs.open(sf, "r")
    local d = textutils.unserialize(f.readAll() or "")
    f.close()
    if type(d) == "table" then PM.styles = d end
  end
  for _, name in ipairs(fs.list(MAP_DIR)) do
    local k = name:match("^(%-?%d+_%-?%d+)%.dat$")
    if k then
      local f = fs.open(fs.combine(MAP_DIR, name), "r")
      local ch = { stamp = tonumber(f.readLine() or "0") or 0, layers = {} }
      local line = f.readLine()
      while line do
        local y, data = line:match("^(-?%d+):(.*)$")
        if y then ch.layers[tonumber(y)] = data end
        line = f.readLine()
      end
      f.close()
      PM.chunks[k] = ch
      PM.count = PM.count + 1
    end
  end
  loadStatus()
end

function PM.savePal()
  if not PM.dirtyPal then return end
  local f = fs.open(fs.combine(MAP_DIR, "palette.txt"), "w")
  for _, n in ipairs(PM.pal) do f.writeLine(n) end
  f.close()
  PM.dirtyPal = false
end

-- Bir hucredeki blok adi (bilinmiyorsa nil)
function PM.get(x, y, z)
  local k = ckey(math.floor(x / 16), math.floor(z / 16))
  local ch = PM.chunks[k]
  local s = ch and ch.layers[y]
  if not s then return nil end
  local dk = k .. "|" .. y
  local vals = PM.dec[dk]
  if not vals then
    if PM.decN > 300 then PM.dec, PM.decN = {}, 0 end
    vals = decode(s)
    PM.dec[dk], PM.decN = vals, PM.decN + 1
  end
  local v = vals[(z % 16) * 16 + x % 16]
  return v and PM.pal[v]
end

-- Disk dolarsa merkeze (sana) en uzak chunk'lari sil
function PM.makeRoom(center, keep)
  if not fs.getFreeSpace or fs.getFreeSpace(MAP_DIR) >= MIN_FREE then PM.diskFull = false; return true end
  local ccx, ccz = math.floor(center.x / 16), math.floor(center.z / 16)
  while fs.getFreeSpace(MAP_DIR) < MIN_FREE do
    local far, fd
    for k in pairs(PM.chunks) do
      local cx, cz = kparse(k)
      local d = math.max(math.abs(cx - ccx), math.abs(cz - ccz))
      if k ~= keep and d > 3 and (not fd or d > fd) then far, fd = k, d end
    end
    if not far then PM.diskFull = true; return false end
    fs.delete(fs.combine(MAP_DIR, far .. ".dat"))
    PM.chunks[far] = nil
    PM.count = PM.count - 1
    PM.skip[far] = true
    PM.evicted = PM.evicted + 1
  end
  PM.diskFull = false
  return true
end

function PM.saveChunk(k)
  local ch = PM.chunks[k]
  local lines = { string.format("%d", ch.stamp) }
  for y, s in pairs(ch.layers) do lines[#lines + 1] = y .. ":" .. s end
  local f = fs.open(fs.combine(MAP_DIR, k .. ".dat"), "w")
  if not f then PM.diskFull = true; return end
  f.write(table.concat(lines, "\n"))
  f.close()
end

-- Kontrolcuden gelen chunk: degisen katmanlari yerel palete cevirip yaz
function PM.merge(msg, center)
  local k = msg.k
  local ch = PM.chunks[k]
  if not ch then
    ch = { stamp = 0, layers = {} }
    PM.chunks[k] = ch
    PM.count = PM.count + 1
  end
  for y, s in pairs(msg.layers or {}) do
    local vals, loc = decode(s), {}
    for i, v in pairs(vals) do
      local name = msg.pal and msg.pal[v]
      if name then loc[i] = palId(name) end
    end
    ch.layers[y] = encode(loc)
    PM.dec[k .. "|" .. y] = nil
  end
  ch.stamp = msg.stamp or ch.stamp
  PM.savePal()
  if PM.makeRoom(center, k) then PM.saveChunk(k) end
end

---------------------------------------------------------------- uygulama durumu
local App = {
  screen = "home",     -- home | hive | map | target | nav | wpedit | storage | drone | dronemore | dronefind
  tab = "ekip",        -- ekip | liste | uyari (madenci takip)
  stack = {},          -- madenci takip ayrinti sayfalari: {kind="team",name} {kind="turtle",id} {kind="alert",key}
  scroll = {},
  cursor = nil,
  running = true,
  mapRet = "home",     -- haritadan geri donulecek ekran
  navRet = "map",      -- yol tarifinden geri donulecek ekran
  targetRet = "map",   -- hedef secimden geri donulecek ekran
}

-- Harita
local M = {
  center = "me",       -- me | target
  target = nil,        -- { kind = "turtle", id } | { kind = "pos", pos, label } | { kind = "wp", id } | { kind = "drone" }
  panX = 0, panZ = 0, dy = 0, s = 1,
  me = nil,            -- GPS konumu
  meAt = 0,            -- son GPS konumunun zamani
  hist = {},           -- son GPS konumlari (yurume yonu icin)
  heading = nil, headingAt = 0,
  cell = nil,          -- dokunulan hucre bilgisi
  press = nil, dragged = false,
}

local function top() return App.stack[#App.stack] end
local function push(page) App.stack[#App.stack + 1] = page; App.cursor = nil end

local function back()
  App.cursor = nil
  if App.screen == "hive" and #App.stack > 0 then
    local p = table.remove(App.stack)
    if p.ret then App.screen = p.ret end
  elseif App.screen == "nav" then
    App.screen = App.navRet or "map"
  elseif App.screen == "target" then
    App.screen = App.targetRet or "map"
  elseif App.screen == "dronemore" then
    App.screen = "drone"
  elseif App.screen == "wpedit" then
    App.screen = App.wpEdit and App.wpEdit.ret or "map"
    App.wpEdit = nil
  elseif App.screen == "map" then
    App.screen = App.mapRet or "home"
    App.mapRet = "home"
  elseif App.screen ~= "home" then
    App.screen = "home"
  end
end

local function pageKey()
  local p = top()
  if App.screen == "hive" and p then return p.kind .. ":" .. tostring(p.name or p.id or p.key) end
  return App.screen .. ":" .. App.tab
end

---------------------------------------------------------------- kayitli konumlar (waypoint)
-- /waypoints.db: { {id=, name=, color=colors.X, x=, y=, z=}, ... } (textutils.serialize).
-- Kok dizinde ve sade bicimde durur: ileride arac/drone otopilotu da bu listeden hedef secebilsin.
local WP_FILE = "/waypoints.db"
local WP_NAME_MAX = 16
local WP_COLORS = {
  colors.red, colors.orange, colors.yellow, colors.lime, colors.green, colors.cyan,
  colors.lightBlue, colors.blue, colors.purple, colors.magenta, colors.pink, colors.white,
}
local WP = { list = {}, nextId = 1 }

function WP.load()
  if not fs.exists(WP_FILE) then return end
  local f = fs.open(WP_FILE, "r")
  if not f then return end
  local d = textutils.unserialize(f.readAll() or "")
  f.close()
  if type(d) ~= "table" then return end
  WP.list, WP.nextId = {}, 1
  for _, w in ipairs(d) do
    if type(w) == "table" and tonumber(w.x) and tonumber(w.y) and tonumber(w.z) then
      w.id = tonumber(w.id) or 0
      WP.list[#WP.list + 1] = w
    end
  end
  for _, w in ipairs(WP.list) do WP.nextId = math.max(WP.nextId, w.id + 1) end
  for _, w in ipairs(WP.list) do
    if w.id < 1 then w.id = WP.nextId; WP.nextId = WP.nextId + 1 end
    w.name = tostring(w.name or ("Konum " .. w.id))
    w.color = tonumber(w.color) or colors.white
  end
end

function WP.save()
  local ok = pcall(function()
    local f = fs.open(WP_FILE, "w")
    if not f then error("acilamadi") end
    f.write(textutils.serialize(WP.list))
    f.close()
  end)
  return ok
end

function WP.get(id)
  for _, w in ipairs(WP.list) do if w.id == id then return w end end
end

function WP.pos(w) return w and { x = w.x, y = w.y, z = w.z } end

-- Ekle (id yoksa) ya da guncelle; donus: kaydedilen konum, kaydetme basarili mi
function WP.put(w)
  local old = w.id and WP.get(w.id)
  if old then
    old.name, old.color, old.x, old.y, old.z = w.name, w.color, w.x, w.y, w.z
    return old, WP.save()
  end
  w.id = WP.nextId
  WP.nextId = WP.nextId + 1
  WP.list[#WP.list + 1] = w
  return w, WP.save()
end

function WP.remove(id)
  for i, w in ipairs(WP.list) do
    if w.id == id then table.remove(WP.list, i); return WP.save() end
  end
  return true
end

-- Yeni / duzenle formu. w: duzenlenecek konum (yoksa yeni), pos: yeni konum icin baslangic koordinati
local function openWpEdit(w, pos)
  local e = { ret = App.screen, focus = 1 }
  if w then
    e.id, e.name, e.color = w.id, w.name, w.color
    pos = w
  else
    e.name, e.color = "", WP_COLORS[#WP.list % #WP_COLORS + 1]
  end
  e.v = { pos and tostring(pos.x) or "", pos and tostring(pos.y) or "", pos and tostring(pos.z) or "" }
  App.wpEdit = e
  App.screen, App.cursor = "wpedit", nil
end

---------------------------------------------------------------- hedef / konum
local function targetPos()
  local t = M.target
  if not t then return nil end
  if t.kind == "turtle" then
    local s = S()
    local m = s and s.byId[t.id]
    return m and m.pos
  end
  if t.kind == "drone" then return App.dronePos and App.dronePos() end
  if t.kind == "wp" then return WP.pos(WP.get(t.id)) end
  return t.pos
end

local function targetLabel()
  local t = M.target
  if not t then return "-" end
  if t.kind == "turtle" then return "#" .. t.id end
  if t.kind == "drone" then return "DRONE" end
  if t.kind == "wp" then local w = WP.get(t.id); return w and w.name or "silinmis konum" end
  return t.label or key(t.pos)
end

local function headingValid() return M.heading ~= nil and now() - M.headingAt < 30 end

-- "45 blok KD, 8 asagi"
local function routeShort(r)
  if not r then return nil end
  if r.dist <= 1 then
    return r.dy == 0 and "burada" or ("burada, " .. vertText(r.dy))
  end
  local s = r.dist .. " blok " .. SECTOR_S[sectorOf(r.ang) + 1]
  if r.dy ~= 0 then s = s .. ", " .. vertText(r.dy) end
  return s
end

-- Haritayi ac (madenci takipten): hedef turtle ya da nokta
local function openMap(target, centerOnTarget)
  App.mapRet = (App.screen == "map") and App.mapRet or App.screen
  if App.mapRet == "map" then App.mapRet = "home" end
  App.screen, App.cursor = "map", nil
  if target then
    M.target = target
    if centerOnTarget or not M.me then M.center = "target" end
  end
  M.panX, M.panZ, M.dy, M.cell = 0, 0, 0, nil
end

local function openTarget()
  App.targetRet = App.screen
  App.screen, App.cursor = "target", nil
end

local function openNav(target)
  if target then M.target = target end
  App.navRet = App.screen
  App.screen, App.cursor = "nav", nil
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
      if App.cursor == sc + i then text(W, y, "<", colors.black, colors.white) end
      if r.fn then buttons[#buttons + 1] = { x1 = 1, x2 = W, y = y, fn = r.fn } end
    end
  end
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

---------------------------------------------------------------- madenci takip sayfalari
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

local function memberRow(t)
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
    if t.autoN then
      local leg = t.autoLeg and (t.autoLeg == 2 and " alt kat" or " ust kat") or ""
      R({ T((" y=%d%s serit %s/%d"):format(t.autoY, leg, tostring(t.autoIdx or "?"), t.autoN), colors.white) })
    else
      local leg = t.autoLeg and (t.autoLeg == 2 and " donus" or " gidis") or ""
      R({ T((" Kat y=%d %s (%s/4)%s"):format(t.autoY, DIR_NAME_TR[t.autoDir] or tostring(t.autoDir or "?"),
        tostring(t.autoIdx or "?"), leg), colors.white) })
    end
    R({ T((" %d rota bitti"):format(t.routes or 0), colors.lightGray) })
  end
  local pct = ("%3d%%"):format(math.floor((t.prog or 0) * 100 + 0.5))
  R({ T(" Rota ", colors.lightGray), B(t.prog, W - 11, colors.lime), T(pct, colors.white) })
  R({ T((" Ekip %d/%d cevrimici"):format(t.on or 0, t.tot or 0), (t.on or 0) < (t.tot or 0) and colors.red or colors.lightGray) })
  if t.minFuel then R({ T(" En dusuk yakit " .. num(t.minFuel), t.minFuel < 500 and colors.red or colors.lightGray) }) end
  if t.tripAge then R({ T((" Sefer %s, %s blok"):format(dur(t.tripAge), num(t.tripMined)), colors.lightGray) }) end
  local leader = teamLeader(t)
  if leader then
    local lp = s.byId[leader].pos
    local rt = route(M.me, lp)
    if rt then R({ T(" Sana: " .. fit(routeShort(rt), W - 7), colors.cyan) }) end
    button("HARITADA GOSTER", colors.cyan, function() openMap({ kind = "turtle", id = leader }, true) end)
  end
  local any = false
  for _, a in ipairs(s.alerts) do
    if a.ent == name and not a.acked and a.sev ~= "info" then
      if not any then header("UYARILAR"); any = true end
      alertRow(a)
    end
  end
  header("TURTLE'LAR")
  if #t.members == 0 then R({ T(" (bos ekip)", colors.gray) }) end
  local group
  for _, m in ipairs(t.members) do
    if m.group and m.group ~= group then
      group = m.group
      local g = s.byTeam[group]
      local gname = group
      R({ T(" " .. group .. " ", colors.cyan), T(g and stateText(g) or "", g and STATE_COLOR[g.state] or colors.gray) },
        function() push({ kind = "team", name = gname }) end)
    end
    memberRow(m)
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
  local rt = route(M.me, m.pos)
  if rt then R({ T(" Sana: " .. fit(routeShort(rt), W - 7), colors.cyan) }) end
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
  if m.pos then
    button("HARITADA GOSTER", colors.cyan, function() openMap({ kind = "turtle", id = m.id }, true) end)
    button("YOL TARIFI", colors.lime, function() openNav({ kind = "turtle", id = m.id }) end)
  end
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
  local on = 0
  for _, t in ipairs(s.turtles) do if t.online then on = on + 1 end end
  R({ T((" %d turtle, %d cevrimici"):format(#s.turtles, on), on < #s.turtles and colors.orange or colors.lightGray) })
  if #s.turtles == 0 then para("Henuz turtle yok.", colors.gray) end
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
      header(tp and tp or "BOSTA")
    end
    memberRow(t)
  end
end

local function pageAlerts()
  local s = S()
  for _, a in ipairs(s.alerts) do alertRow(a) end
  if #s.alerts == 0 then R({ T(" Uyari yok, her sey yolunda.", colors.lime) }) end
  if #s.outposts > 0 then
    header("KARAKOLLAR")
    for _, o in ipairs(s.outposts) do
      local col = (o.server and not o.online) and colors.red or (o.warn and colors.orange or colors.white)
      local pos, label = o.pos, "K " .. o.name
      R({ T(" K " .. fit(o.name, 10), col), T(" " .. key(o.pos), colors.gray) },
        pos and function() openMap({ kind = "pos", pos = pos, label = label }, true) end)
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
      local mid = a.mid
      button("TURTLE #" .. mid, colors.lightBlue, function() push({ kind = "turtle", id = mid }) end)
      if m.pos then
        button("HARITADA GOSTER", colors.cyan, function() openMap({ kind = "turtle", id = mid }, true) end)
        button("YOL TARIFI", colors.lime, function() openNav({ kind = "turtle", id = mid }) end)
      end
      pos = nil
    end
  end
  if pos then
    button("HARITADA GOSTER " .. key(pos), colors.cyan, function() openMap({ kind = "pos", pos = pos, label = "uyari" }, true) end)
  end
  if a.ent and s.byTeam[a.ent] then
    local ent = a.ent
    button("EKIP: " .. ent, colors.lightBlue, function() push({ kind = "team", name = ent }) end)
  end
end

---------------------------------------------------------------- harita
local SLOT_FALLBACK = "?"

-- Hucre gorunumu ve onemi (olcek >1 iken s*s blogun en onemlisi gosterilir)
local function cellStyle(name)
  if not name then return 0, " ", colors.black, colors.black end
  if PASSABLE[name] then
    if name == "water" then return 2, "~", colors.lightBlue, colors.blue end
    if name == "lava" then return 3, "~", colors.yellow, colors.orange end
    return 2, " ", colors.gray, colors.gray
  end
  local e = PM.styles[name]
  if e then
    local c = e.color or colors.white
    return e.list == "focus" and 5 or 4, e.sym or " ", DARK[c] and colors.white or colors.black, c
  end
  if name:find("bedrock") then return 1, "#", colors.gray, colors.black end
  return 1, " ", colors.lightGray, colors.lightGray
end

-- Merkez: sen (GPS), hedef, ya da ilk bulunan ekip/turtle/karakol
local function mapBase()
  if M.center == "target" and targetPos() then return targetPos() end
  if M.me then return M.me end
  if targetPos() then return targetPos() end
  local s = S()
  if s then
    for _, t in ipairs(s.teams) do
      if not t.parent then
        local id = teamLeader(t)
        if id then return s.byId[id].pos end
      end
    end
    for _, t in ipairs(s.turtles) do if t.pos then return t.pos end end
    for _, o in ipairs(s.outposts) do if o.pos then return o.pos end end
  end
  return { x = 0, y = 64, z = 0 }
end

local MAP_Y0 = 2
local function mapView()
  local b = mapBase()
  local w, h = W, H - 3      -- satir 2..H-2 harita, H-1 bilgi, H dugmeler
  local cx, cz, y = b.x + M.panX, b.z + M.panZ, b.y + M.dy
  return { cx = cx, cz = cz, y = y, w = w, h = h, s = M.s,
    x0 = cx - math.floor(w / 2) * M.s, z0 = cz - math.floor(h / 2) * M.s }
end

-- Senkron merkezi: once sen, yoksa haritanin merkezi
local function syncCenter()
  if M.me then return M.me end
  local v = mapView()
  return { x = v.cx, z = v.cz }
end

-- Bir hucrenin en onemli blogu ve koordinati
local function bestIn(v, col, row)
  local bx, bz = v.x0 + col * v.s, v.z0 + row * v.s
  local best, name, px, pz = -1, nil, bx, bz
  local ch, fg, bg = " ", colors.black, colors.black
  for dz = 0, v.s - 1 do
    for dx = 0, v.s - 1 do
      local n = PM.get(bx + dx, v.y, bz + dz)
      local p, c2, f2, b2 = cellStyle(n)
      if p > best then best, name, px, pz, ch, fg, bg = p, n, bx + dx, bz + dz, c2, f2, b2 end
    end
  end
  return ch, fg, bg, name, px, pz
end

local function drawMapScreen()
  local v = mapView()
  local w, h = v.w, v.h
  local T_, F_, B_ = {}, {}, {}
  for r = 0, h - 1 do
    T_[r], F_[r], B_[r] = {}, {}, {}
    for c = 0, w - 1 do
      local ch, fg, bg = bestIn(v, c, r)
      T_[r][c], F_[r][c], B_[r][c] = ch, fg, bg
    end
  end
  local function cellOf(p)
    local c, r = math.floor((p.x - v.x0) / v.s), math.floor((p.z - v.z0) / v.s)
    if c < 0 or c >= w or r < 0 or r >= h then return nil end
    return c, r
  end
  local prio = {}
  local function put(p, ch, fg, pr, bg)
    local c, r = cellOf(p)
    if not c then return end
    local k = r * w + c
    if prio[k] and prio[k] >= pr then return end
    prio[k] = pr
    T_[r][c], F_[r][c] = ch, fg
    if bg then B_[r][c] = bg
    elseif B_[r][c] == colors.gray or B_[r][c] == fg then B_[r][c] = colors.black end
  end
  -- hedefe giden cizgi (senden hedefe, yatay duzlemde)
  local tp = targetPos()
  if M.me and tp then
    local x0, z0 = (M.me.x - v.x0) / v.s, (M.me.z - v.z0) / v.s
    local x1, z1 = (tp.x - v.x0) / v.s, (tp.z - v.z0) / v.s
    local n = math.floor(math.max(math.abs(x1 - x0), math.abs(z1 - z0)))
    for i = 1, n - 1 do
      local c = math.floor(x0 + (x1 - x0) * i / n + 0.5)
      local r = math.floor(z0 + (z1 - z0) * i / n + 0.5)
      if c >= 0 and c < w and r >= 0 and r < h and i % 2 == 0 then
        prio[r * w + c] = 1
        T_[r][c], F_[r][c] = "\7", colors.yellow
        if B_[r][c] == colors.yellow then F_[r][c] = colors.black end
      end
    end
  end
  local s = S()
  if s then
    for _, o in ipairs(s.outposts) do
      if o.pos and math.abs(o.pos.y - v.y) <= 1 then put(o.pos, "K", colors.orange, 3) end
      for _, p in ipairs(o.points or {}) do
        if p.pos and p.pos.y == v.y then put(p.pos, p.type == "fuel" and "Y" or "B", colors.orange, 2) end
      end
    end
    for _, t in ipairs(s.turtles) do
      if t.pos then
        local dy = t.pos.y - v.y
        if dy == 0 then
          local fg = t.online and (t.busy and colors.yellow or colors.white) or colors.red
          put(t.pos, t.char or SLOT_FALLBACK, fg, 10)
        elseif math.abs(dy) <= 3 then
          put(t.pos, t.char or SLOT_FALLBACK, t.online and colors.lightGray or colors.red, 5)
        end
      end
    end
  end
  -- kayitli konumlar: isminin bas harfi, kendi renginde (ayni katta zemin, yakin katta yazi rengi)
  for _, wp in ipairs(WP.list) do
    local dy = wp.y - v.y
    if dy == 0 then
      put(wp, (wp.name:sub(1, 1):upper() .. "?"):sub(1, 1), DARK[wp.color] and colors.white or colors.black, 6, wp.color)
    elseif math.abs(dy) <= 3 then
      put(wp, (wp.name:sub(1, 1):lower() .. "?"):sub(1, 1), wp.color, 4)
    end
  end
  -- drone (havada oldugu icin her katta gosterilir; baglanti yoksa son bilinen yeri gri)
  local dp = App.dronePos and App.dronePos()
  if dp then put(dp, "D", colors.black, 15, App.droneLive() and colors.orange or colors.lightGray) end
  if M.target and M.target.kind == "pos" and tp and math.abs(tp.y - v.y) <= 3 then put(tp, "X", colors.white, 8, colors.red) end
  -- hedef (yanip soner)
  if tp and (math.abs(tp.y - v.y) <= 3 or M.target.kind == "drone") and (os.clock() * 2) % 2 < 1.2 then
    local c, r = cellOf(tp)
    if c then T_[r][c] = T_[r][c] == " " and "X" or T_[r][c]; F_[r][c], B_[r][c] = colors.black, colors.white end
  end
  if M.me then put(M.me, "\2", colors.magenta, 20, math.abs(M.me.y - v.y) <= 2 and colors.white or nil) end
  -- hedef ekran disindaysa kenarda ok
  if tp and not cellOf(tp) then
    local dx, dz = (tp.x - v.cx) / v.s, (tp.z - v.cz) / v.s
    local hw, hh = (w - 1) / 2, (h - 1) / 2
    local k = math.max(math.abs(dx) / hw, math.abs(dz) / hh)
    local c = math.floor(hw + dx / k + 0.5)
    local r = math.floor(hh + dz / k + 0.5)
    c, r = math.max(0, math.min(w - 1, c)), math.max(0, math.min(h - 1, r))
    local arrow = ({ "^", "/", ">", "\\", "v", "/", "<", "\\" })[sectorOf(angleOf(dx, dz)) + 1]
    T_[r][c], F_[r][c], B_[r][c] = arrow, colors.black, colors.yellow
  end
  for r = 0, h - 1 do
    local t, f, b = {}, {}, {}
    for c = 0, w - 1 do t[c + 1], f[c + 1], b[c + 1] = T_[r][c], hex(F_[r][c]), hex(B_[r][c]) end
    term.setCursorPos(1, MAP_Y0 + r)
    term.blit(table.concat(t), table.concat(f), table.concat(b))
  end
  App.mapRect = { x1 = 1, y1 = MAP_Y0, x2 = w, y2 = MAP_Y0 + h - 1, v = v }

  -- bilgi satiri
  local iy = H - 1
  fillLine(iy, colors.black)
  local info, col = nil, colors.lightGray
  local cl = M.cell
  local infoW = W
  if cl and now() - cl.at < 6 then
    info, col = ("%d,%d,%d %s"):format(cl.x, cl.y, cl.z, cl.name and short(cl.name) or "bilinmiyor"), colors.white
    -- dokunulan hucreyi konum olarak kaydet
    infoW = W - 6
    btn(W - 5, iy, "+KONUM", colors.lime, colors.black, function()
      M.cell = nil
      openWpEdit(nil, { x = cl.x, y = cl.y, z = cl.z })
    end)
  elseif M.target then
    local rt = route(M.me, tp)
    local lab = targetLabel()
    if M.target.kind == "turtle" and s and s.byId[M.target.id] and not s.byId[M.target.id].online then lab = lab .. " KAYIP" end
    if rt then info = "> " .. lab .. " " .. routeShort(rt)
    elseif tp then info = "> " .. lab .. " " .. key(tp) .. (M.me and "" or " (GPS yok)")
    else info = "> " .. lab .. " konumu bilinmiyor" end
    col = colors.yellow
    buttons[#buttons + 1] = { x1 = 1, x2 = W, y = iy, fn = function() openNav() end }
  elseif M.me then
    info, col = "Sen: " .. key(M.me), colors.magenta
  else
    info, col = "GPS yok - merkez " .. v.cx .. "," .. v.y .. "," .. v.cz, colors.orange
  end
  text(1, iy, fit(info, infoW), col)

  -- dugmeler
  local by = H
  fillLine(by, colors.gray)
  local x = 1
  x = btn(x, by, "-", colors.lightGray, colors.black, function() M.dy = M.dy - 1 end)
  local yl = ("y%d"):format(v.y)
  text(x, by, yl, M.dy ~= 0 and colors.yellow or colors.white, colors.gray); x = x + #yl
  x = btn(x, by, "+", colors.lightGray, colors.black, function() M.dy = M.dy + 1 end) + 1
  x = btn(x, by, "x" .. M.s, colors.lightGray, colors.black, function()
    M.s = (M.s == 1 and 2) or (M.s == 2 and 4) or 1
  end) + 1
  x = btn(x, by, "BEN", (M.center == "me" and M.panX == 0 and M.panZ == 0) and colors.magenta or colors.lightGray, colors.black, function()
    M.center, M.panX, M.panZ, M.dy = "me", 0, 0, 0
  end) + 1
  x = btn(x, by, "HEDEF", colors.lightGray, colors.black, openTarget) + 1
  if M.target and x + 2 <= W then
    btn(x, by, "YOL", colors.lime, colors.black, function() openNav() end)
  end
end

-- Haritada bir hucreye dokunuldu
local function mapTap(sx, sy)
  local R0 = App.mapRect
  if not R0 then return end
  local v = R0.v
  local col, row = sx - 1, sy - R0.y1
  local bx, bz = v.x0 + col * v.s, v.z0 + row * v.s
  local s = S()
  -- turtle (once ayni kat)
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
    if M.target and M.target.kind == "turtle" and M.target.id == best.id then
      App.screen = "hive"
      push({ kind = "turtle", id = best.id, ret = "map" })
    else
      M.target, M.cell = { kind = "turtle", id = best.id }, nil
    end
    return
  end
  local dp = App.dronePos and App.dronePos()
  if dp and dp.x >= bx and dp.x < bx + v.s and dp.z >= bz and dp.z < bz + v.s then
    if M.target and M.target.kind == "drone" then App.openDrone() else M.target, M.cell = { kind = "drone" }, nil end
    return
  end
  -- kayitli konum (ayni kata en yakini); secili olana tekrar dokunmak duzenlemeyi acar
  local wbest, wdy
  for _, wp in ipairs(WP.list) do
    if wp.x >= bx and wp.x < bx + v.s and wp.z >= bz and wp.z < bz + v.s and math.abs(wp.y - v.y) <= 3 then
      local d = math.abs(wp.y - v.y)
      if not wdy or d < wdy then wbest, wdy = wp, d end
    end
  end
  if wbest then
    if M.target and M.target.kind == "wp" and M.target.id == wbest.id then openWpEdit(wbest)
    else M.target, M.cell = { kind = "wp", id = wbest.id }, nil end
    return
  end
  if s then
    for _, o in ipairs(s.outposts) do
      local p = o.pos
      if p and p.x >= bx and p.x < bx + v.s and p.z >= bz and p.z < bz + v.s then
        M.target, M.cell = { kind = "pos", pos = p, label = "K " .. o.name }, nil
        return
      end
    end
  end
  local _, _, _, name, px, pz = bestIn(v, col, row)
  M.cell = { x = px, y = v.y, z = pz, name = name, at = now() }
end

---------------------------------------------------------------- hedef secimi
local function pageTarget()
  local s = S()
  if M.target then
    button("HEDEFI KALDIR (" .. targetLabel() .. ")", colors.lightGray, function()
      M.target = nil
      if M.center == "target" then M.center = "me" end
      back()
    end)
  end
  local function choose(tg)
    return function()
      M.target = tg
      if not M.me then M.center = "target" end
      back()
    end
  end
  header("KONUMLARIM")
  button("+ YENI KONUM EKLE", colors.lime, function() openWpEdit() end)
  local cur = M.target and M.target.kind == "wp" and WP.get(M.target.id)
  if cur then button("DUZENLE: " .. cur.name, colors.lightGray, function() openWpEdit(cur) end) end
  local wl = {}
  for _, wp in ipairs(WP.list) do wl[#wl + 1] = { w = wp, r = route(M.me, wp) } end
  table.sort(wl, function(a, b)
    if a.r and b.r then return a.r.dist + math.abs(a.r.dy) < b.r.dist + math.abs(b.r.dy) end
    return a.w.name:lower() < b.w.name:lower()
  end)
  for _, e in ipairs(wl) do
    local wp = e.w
    R({ T(" ", nil, wp.color), T(" " .. padr(wp.name, 9) .. " ", colors.white),
      T(fit(e.r and routeShort(e.r) or key(wp), W - 12), colors.lightGray) }, choose({ kind = "wp", id = wp.id }))
  end
  local dp = App.dronePos and App.dronePos()
  if dp then
    header("DRONE")
    local r = route(M.me, dp)
    R({ T(" D drone ", colors.orange), T(fit(r and routeShort(r) or key(dp), W - 9), colors.lightGray) }, choose({ kind = "drone" }))
  end
  if not s then para("Madenci kontrolcusunden veri yok.", colors.gray); return end
  local list = {}
  for _, t in ipairs(s.turtles) do
    if t.pos then list[#list + 1] = { t = t, r = route(M.me, t.pos) } end
  end
  table.sort(list, function(a, b)
    if a.r and b.r then return a.r.dist + math.abs(a.r.dy) < b.r.dist + math.abs(b.r.dy) end
    return a.t.id < b.t.id
  end)
  header("TURTLE'LAR" .. (M.me and " (yakindan)" or ""))
  for _, e in ipairs(list) do
    local t = e.t
    local col = t.online and colors.white or colors.red
    local where = e.r and routeShort(e.r) or key(t.pos)
    R({ T(("%s#%-4d"):format(t.char or "?", t.id), col), T(fit(where, W - 7), colors.lightGray) },
      choose({ kind = "turtle", id = t.id }))
  end
  if #s.outposts > 0 then
    header("KARAKOLLAR")
    for _, o in ipairs(s.outposts) do
      if o.pos then
        local r = route(M.me, o.pos)
        R({ T(" K " .. fit(o.name, 8) .. " ", colors.orange), T(fit(r and routeShort(r) or key(o.pos), W - 12), colors.lightGray) },
          choose({ kind = "pos", pos = o.pos, label = "K " .. o.name }))
      end
    end
  end
  local any = false
  for _, a in ipairs(s.alerts) do
    if a.pos and not a.mid then
      if not any then header("UYARI NOKTALARI"); any = true end
      R({ T(" ! " .. fit(a.text, W - 3), SEV_COLOR[a.sev] or colors.white) }, choose({ kind = "pos", pos = a.pos, label = "uyari" }))
    end
  end
end

---------------------------------------------------------------- yol tarifi
local VEC8 = { { 0, -1 }, { 1, -1 }, { 1, 0 }, { 1, 1 }, { 0, 1 }, { -1, 1 }, { -1, 0 }, { -1, -1 } }
local SPOKE = { "|", "/", "-", "\\", "|", "/", "-", "\\" }
local HEAD = { "^", "/", ">", "\\", "v", "/", "<", "\\" }

local function drawNav()
  local tp = targetPos()
  fillLine(2, colors.black)
  if not M.target then
    text(2, 3, "Hedef secilmedi.", colors.orange)
    btn(2, 5, " HEDEF SEC ", colors.lightGray, colors.black, openTarget)
    return
  end
  local s = S()
  local lab = targetLabel()
  local sub
  if M.target.kind == "turtle" and s and s.byId[M.target.id] then
    local m = s.byId[M.target.id]
    lab = lab .. " " .. (m.unit and (m.unit .. "/" .. (SLOT_TR[m.slot] or m.slot or "?")) or "bosta")
    sub = m.online and (AGENT_TR[m.state] or tostring(m.state)) or ("KAYIP " .. dur(m.seenAgo or 0))
    text(1, 3, " " .. fit(sub, W - 1), m.online and colors.lightGray or colors.red)
  end
  if M.target.kind == "wp" and tp then text(1, 3, " " .. fit(key(tp), W - 1), colors.lightGray) end
  text(1, 2, " Hedef: " .. fit(lab, W - 8), colors.yellow)
  local rt = route(M.me, tp)
  local cx, cy = math.floor(W / 2) + 1, 9
  local rel = headingValid()
  -- pusula gulu
  local tsec = rt and sectorOf(rt.ang)
  local hsec = rel and sectorOf(M.heading) or 0
  local dsec = tsec and (tsec - hsec) % 8
  for d = 0, 7 do
    local v = VEC8[d + 1]
    local on = (d == dsec) and rt and rt.dist > 1
    for i = 1, 3 do
      local ch = (on and i == 3) and HEAD[d + 1] or SPOKE[d + 1]
      text(cx + v[1] * i * 2, cy + v[2] * i, ch, on and colors.black or colors.gray, on and colors.yellow or colors.black)
    end
  end
  if rel then
    text(cx - 2, cy - 4, "ILERI", colors.white)
    text(cx - 2, cy + 4, "GERI", colors.lightGray)
    text(cx + 8, cy, "SAG", colors.lightGray)
    text(cx - 10, cy, "SOL", colors.lightGray)
  else
    for d = 0, 7 do
      local v = VEC8[d + 1]
      local lbl = SECTOR_S[d + 1]
      text(cx + v[1] * 8 - (v[1] == 0 and math.floor(#lbl / 2) or (v[1] < 0 and #lbl - 1 or 0)), cy + v[2] * 4, lbl,
        d == 0 and colors.red or colors.lightGray)
    end
  end
  text(cx, cy, "\2", colors.magenta)

  local y = 15
  if not M.me then
    text(2, y, "GPS yok!", colors.red)
    text(2, y + 1, fit("GPS kulesinin menzilinde ol.", W - 2), colors.gray)
  elseif not tp then
    text(2, y, "Hedefin konumu bilinmiyor.", colors.orange)
  elseif rt.dist <= 1 and rt.dy == 0 then
    text(2, y, "HEDEFE VARDIN!", colors.lime)
  else
    if rt.dist > 1 then
      text(2, y, rt.dist .. " blok " .. SECTOR[sectorOf(rt.ang) + 1], colors.white)
      local ew = rt.dx ~= 0 and (math.abs(rt.dx) .. (rt.dx > 0 and " dogu" or " bati")) or nil
      local ns = rt.dz ~= 0 and (math.abs(rt.dz) .. (rt.dz > 0 and " guney" or " kuzey")) or nil
      text(2, y + 1, fit(table.concat({ ew, ns }, ", "), W - 2), colors.lightGray)
    else
      text(2, y, "Tam ustunde / altinda", colors.white)
    end
    text(2, y + 2, vertText(rt.dy, true), rt.dy == 0 and colors.lightGray or colors.cyan)
    if rel then
      if rt.dist > 1 then text(2, y + 3, fit("Yonun: " .. REL[dsec + 1], W - 2), colors.yellow) end
    else
      text(2, y + 3, fit("(yurudukce ok sana gore doner)", W - 2), colors.gray)
    end
  end
  fillLine(H, colors.gray)
  local x = btn(1, H, " HARITA ", colors.lightGray, colors.black, function()
    if App.navRet == "map" then back() else openMap() end
  end) + 1
  x = btn(x, H, " HEDEF ", colors.lightGray, colors.black, openTarget) + 1
  local cur = M.target.kind == "wp" and WP.get(M.target.id)
  if cur then btn(x, H, " DUZENLE ", colors.lightGray, colors.black, function() openWpEdit(cur) end) end
end

---------------------------------------------------------------- konum formu (yeni / duzenle)
-- Alanlar: 1 isim, 2 X, 3 Y, 4 Z. Klavye: yaz, Backspace sil, Enter/Tab/asagi sonraki alan,
-- yukari onceki; son alanda Enter kaydeder. Koordinatta "-" isareti cevirir.
local WP_AXIS = { "x", "y", "z" }

local function wpField(i)
  local e = App.wpEdit
  if i == 1 then return e.name end
  return e.v[i - 1]
end

local function wpSetField(i, val)
  local e = App.wpEdit
  if i == 1 then e.name = val else e.v[i - 1] = val end
end

local function wpType(c)
  local e = App.wpEdit
  local i = e.focus
  local v = wpField(i)
  if i == 1 then
    if #v < WP_NAME_MAX and c:match("^[%w%p ]$") then wpSetField(i, v .. c) end
  elseif c == "-" then
    wpSetField(i, v:sub(1, 1) == "-" and v:sub(2) or ("-" .. v))
  elseif c:match("^%d$") and #v < 9 then
    wpSetField(i, v .. c)
  end
  e.err = nil
end

local function wpMine()
  local e = App.wpEdit
  if not M.me or now() - M.meAt > 10 then e.err = "GPS yok, konumun bilinmiyor"; return end
  e.v = { tostring(M.me.x), tostring(M.me.y), tostring(M.me.z) }
  e.focus, e.err = 3, nil   -- cogunlukla yukseklik degistirilir (orn. 2 blok ust)
end

local function wpNudge(axis, d)
  local e = App.wpEdit
  local n = tonumber(e.v[axis]) or (M.me and M.me[WP_AXIS[axis]]) or 0
  e.v[axis], e.focus, e.err = tostring(math.floor(n) + d), axis + 1, nil
end

local function wpSave()
  local e = App.wpEdit
  local name = e.name:gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then e.err, e.focus = "Bir isim yaz", 1; return end
  local c = {}
  for i, a in ipairs(WP_AXIS) do
    if not e.v[i]:match("^%-?%d+$") then
      e.err = a:upper() .. (e.v[i] == "" and " bos (POZISYONUM'a bas ya da yaz)" or " bir tam sayi olmali")
      e.focus = i + 1
      return
    end
    c[a] = tonumber(e.v[i])
  end
  local w, ok = WP.put({ id = e.id, name = name, color = e.color, x = c.x, y = c.y, z = c.z })
  if not ok then e.err = "Kaydedilemedi (disk dolu?)"; return end
  local isNew = not e.id
  back()
  if isNew then
    -- yeni konum hemen hedef olur (yol tarifi icin); hedef sayfasindan gelindiyse onu da kapat
    M.target = { kind = "wp", id = w.id }
    if App.screen == "target" then back() end
  end
end

local function wpDelete()
  local e = App.wpEdit
  if not e.id then return end
  if not e.delAt or now() - e.delAt > 2 then e.delAt, e.err = now(), "Silmek icin SIL'e tekrar bas"; return end
  if not WP.remove(e.id) then e.err = "Silinemedi (disk?)"; return end
  if M.target and M.target.kind == "wp" and M.target.id == e.id then
    M.target = nil
    if M.center == "target" then M.center = "me" end
  end
  local ret = e.ret
  back()
  if ret == "nav" then back() end   -- silinen hedefin yol tarifinde kalma
end

local function wpKey(k)
  local e = App.wpEdit
  if k == keys.backspace then
    local v = wpField(e.focus)
    wpSetField(e.focus, v:sub(1, -2))
    e.err = nil
  elseif k == keys.enter or k == keys.numPadEnter then
    if e.focus == 4 then wpSave() else e.focus = e.focus + 1 end
  elseif k == keys.tab or k == keys.down then
    e.focus = e.focus % 4 + 1
  elseif k == keys.up then
    e.focus = (e.focus + 2) % 4 + 1
  end
end

local function drawWpEdit()
  local e = App.wpEdit
  local cur
  local function field(i, x, y, w)
    local focused = e.focus == i
    local v = wpField(i)
    local shown = #v >= w and v:sub(#v - w + 2) or v
    text(x, y, padr(shown, w), colors.black, focused and colors.white or colors.lightGray)
    buttons[#buttons + 1] = { x1 = x, x2 = x + w - 1, y = y, fn = function() e.focus = i end }
    if focused then cur = { x = x + #shown, y = y } end
  end
  text(2, 3, "ISIM", colors.lightGray)
  field(1, 2, 4, W - 2)

  text(2, 6, "RENK", colors.lightGray)
  for i, c in ipairs(WP_COLORS) do
    local x, y = 2 + (i - 1) % 6 * 4, 7 + math.floor((i - 1) / 6)
    local sel = c == e.color
    text(x, y, sel and "[  ]" or "    ", DARK[c] and colors.white or colors.black, c)
    buttons[#buttons + 1] = { x1 = x, x2 = x + 3, y = y, fn = function() e.color = c end }
  end

  text(2, 10, "KORDINAT", colors.lightGray)
  for i, a in ipairs(WP_AXIS) do
    local y = 10 + i
    text(2, y, a:upper(), colors.white)
    field(i + 1, 4, y, 12)
    btn(17, y, " - ", colors.gray, colors.white, function() wpNudge(i, -1) end)
    btn(21, y, " + ", colors.gray, colors.white, function() wpNudge(i, 1) end)
  end

  btn(2, 15, padr(" POZISYONUM", W - 2), colors.cyan, colors.black, wpMine)
  local gpsOk = M.me and now() - M.meAt <= 10
  text(2, 16, fit(gpsOk and ("sen: " .. key(M.me)) or "GPS yok", W - 2), gpsOk and colors.gray or colors.orange)
  if e.err then text(2, 17, fit(e.err, W - 2), colors.red) end

  fillLine(H, colors.gray)
  local x = btn(1, H, " KAYDET ", colors.lime, colors.black, wpSave) + 1
  x = btn(x, H, " IPTAL ", colors.lightGray, colors.black, back) + 1
  if e.id then
    local armed = e.delAt and now() - e.delAt <= 2
    btn(W - 4, H, " SIL ", armed and colors.red or colors.lightGray, armed and colors.white or colors.black, wpDelete)
  end

  if cur and cur.x <= W then
    term.setCursorPos(cur.x, cur.y)
    term.setTextColor(colors.black)
    term.setCursorBlink(true)
  end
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

---------------------------------------------------------------- drone kumandasi
-- drone/drone.lua ile ayni protokol ("kargo_drone"):
--   {t="find"} -> drone {t="here", name}
--   {t="cmd", fwd, side, up, yaw, winch}: drone 1 sn icinde yenisi gelmezse komutu sifirlar,
--     bu yuzden drone ekranindayken surekli gonderilir (tus basili degilken sifir).
--   {t="act", a="arm|kill|auto|home|sethome|log|call|follow", x, y, z}
--   {t="act", a="fpos", x, y, z}: takipteyken (pesime) saniyede bir oyuncunun konumu; ekran
--     kapaliyken de gider. Drone takipte degilse yok sayar.
--   drone, son 5 sn'de komut gonderen kumandalara 4 Hz {t="tel", goal="call|home|follow", ...} yollar.
--
-- Ekranlar: "drone" (sade: cagir, eve, kalk/in, acil) ve "dronemore" ("..." : elle kumanda, ayarlar).
-- Klavye kisayollari sadece o an ekranda gorunen dugmeler icin calisir.
local D = {
  cfg = {}, held = {}, touchKey = nil,
  tel = nil, telAt = 0, pos = nil, posAt = 0,
  note = nil, noteAt = 0, found = {}, findAt = 0,
  timer = nil, frame = 0, killAt = 0,
  follow = nil,        -- pesime: { since, sentAt } (drone takipteyken konum gonderilir)
}
local D_AXES = {
  w = { "fwd", 1 }, s = { "fwd", -1 }, d = { "side", 1 }, a = { "side", -1 },
  e = { "yaw", 1 }, q = { "yaw", -1 }, space = { "up", 1 }, leftShift = { "up", -1 }, rightShift = { "up", -1 },
  z = { "winch", 1 }, x = { "winch", -1 },
}
-- ekrana gore kisayollar (ekranda olmayan dugmenin kisayolu calismaz)
local D_MAIN_ACTS = { c = "call", p = "follow", h = "home", t = "arm", k = "kill", m = "more" }
local D_MORE_ACTS = { g = "auto", j = "sethome", l = "log", r = "pick" }
local DKEY, DMAIN, DMORE = {}, {}, {}
for n, v in pairs(D_AXES) do if keys[n] then DKEY[keys[n]] = v end end
for n, v in pairs(D_MAIN_ACTS) do if keys[n] then DMAIN[keys[n]] = v end end
for n, v in pairs(D_MORE_ACTS) do if keys[n] then DMORE[keys[n]] = v end end
local D_MODES = { manuel = "MANUEL", auto = "OTOPILOT", land = "INIYOR", travel = "YOLDA" }
local D_GOALS = { call = "SANA GELIYOR", home = "EVE GIDIYOR", follow = "TAKIPTE" }
local function droneScreen(sc) return sc == "drone" or sc == "dronemore" end
local D_TICK = 0.15

function D.load()
  if not fs.exists(DRONE_CFG) then return end
  local f = fs.open(DRONE_CFG, "r")
  local d = textutils.unserialize(f.readAll() or "")
  f.close()
  if type(d) ~= "table" then return end
  D.cfg = d
  if type(d.lastPos) == "table" and d.lastPos.x then D.pos, D.posAt = d.lastPos, d.lastPosAt or 0 end
end

function D.save()
  local f = fs.open(DRONE_CFG, "w")
  if f then f.write(textutils.serialize(D.cfg)); f.close() end
end

function D.live() return D.tel ~= nil and now() - D.telAt < 2 end
function D.say(s) D.note, D.noteAt = s, now() end

function D.send(msg)
  if D.cfg.drone and Net.modem then rednet.send(D.cfg.drone, msg, DRONE_PROTO) end
end

function D.sendCmd()
  local cmd = { t = "cmd", fwd = 0, side = 0, up = 0, yaw = 0, winch = 0 }
  for k in pairs(D.held) do
    local m = DKEY[k]
    if m then cmd[m[1]] = cmd[m[1]] + m[2] end
  end
  D.send(cmd)
end

function D.press(k) if DKEY[k] and not D.held[k] then D.held[k] = true; D.sendCmd() end end
function D.release(k) if D.held[k] then D.held[k] = nil; D.sendCmd() end end
function D.releaseAll()
  D.touchKey = nil
  if next(D.held) then D.held = {}; D.sendCmd() end
end

function D.act(a)
  if not D.cfg.drone then return end
  if a == "more" then App.screen = "dronemore"; return end
  if a == "pick" then App.screen = "dronefind"; D.find(); return end
  if a == "call" or a == "follow" then
    if not M.me or now() - M.meAt > 10 then D.say("GPS yok, konumun bilinmiyor"); return end
    D.send({ t = "act", a = a, x = M.me.x + 0.5, y = M.me.y, z = M.me.z + 0.5 })
    if a == "follow" then
      D.follow = { since = now(), sentAt = now() }
      D.say("Takip: inmesi icin IN")
    else
      D.follow = nil
      D.say(("Konumuna geliyor: %d %d %d"):format(M.me.x, M.me.y, M.me.z))
    end
    return
  end
  if a == "home" or a == "arm" then D.follow = nil end
  if a == "home" then D.say("Eve gonderildi") end
  if a == "kill" then
    if now() - D.killAt < 1.5 then D.say("ACIL DURDURMA gonderildi"); D.killAt = 0
    else D.killAt = now(); D.say("Acil durdurma: 1.5 sn icinde tekrar bas") end
  end
  D.send({ t = "act", a = a })
end

function D.find()
  D.found, D.findAt = {}, now()
  if Net.modem then rednet.broadcast({ t = "find" }, DRONE_PROTO) end
end

function D.pick(id, name)
  if id ~= D.cfg.drone then D.tel, D.telAt, D.pos, D.posAt = nil, 0, nil, 0; D.cfg.lastPos = nil end
  D.cfg.drone, D.cfg.name = id, name
  D.save()
end

-- Drone ekranini ac (drone secilmediyse once ara)
function D.open()
  App.cursor = nil
  if D.cfg.drone then App.screen = "drone" else App.screen = "dronefind"; D.find() end
end

-- Drone ekranindan cikinca: tuslari birak, son konumu sakla
function D.leave()
  D.releaseAll()
  if D.pos and D.posAt > (D.cfg.lastPosAt or 0) then
    D.cfg.lastPos, D.cfg.lastPosAt = D.pos, D.posAt
    D.save()
  end
end

-- Takip ediliyor mu (telefon tarafi; drone'dan gelen durumla dogrulanir)
function D.following() return D.follow ~= nil end

-- Her 0.5 sn (hangi ekranda olursa olsun): takipteyken konumu gonder
function D.tick()
  local f = D.follow
  if not f then return end
  local t = now()
  -- drone takipten cikti mi (IN, elle kumanda, acil durdurma, baska telefon...)
  if D.live() and t - f.since > 3 and (D.tel.mode ~= "travel" or D.tel.goal ~= "follow") then
    D.follow = nil
    D.say("Takip bitti")
    return
  end
  if t - f.sentAt >= 1 and M.me and t - M.meAt < 5 then
    f.sentAt = t
    D.send({ t = "act", a = "fpos", x = M.me.x + 0.5, y = M.me.y, z = M.me.z + 0.5 })
  end
end

-- Uzaklik kutusu: 2 satir + renk
function D.distText()
  if not D.pos then return "DRONE KONUMU YOK", "baglaninca gorunur", colors.lightGray end
  local rt = route(M.me, D.pos)
  if not rt then return "SENIN KONUMUN YOK", "GPS menzilinde ol", colors.lightGray end
  local d = math.floor(math.sqrt(rt.dx * rt.dx + rt.dz * rt.dz + rt.dy * rt.dy) + 0.5)
  local l1 = d <= 2 and "YANINDA" or (d .. " BLOK UZAKTA")
  local parts = {}
  if rt.dist > 1 then parts[#parts + 1] = SECTOR[sectorOf(rt.ang) + 1] end
  if rt.dy ~= 0 then parts[#parts + 1] = math.abs(rt.dy) .. (rt.dy > 0 and " yukarida" or " asagida") end
  local l2 = table.concat(parts, ", ")
  if not D.live() and D.posAt > 0 then l2 = "son gorulme " .. dur(now() - D.posAt) .. " once" end
  return l1, l2, D.live() and colors.white or colors.lightGray
end

-- Mesaj satiri: once bizim notumuz (yeniyse), sonra drone'un mesaji
function D.message()
  if D.note and now() - D.noteAt < 4 then return D.note, colors.yellow end
  if D.live() and D.tel.msg and D.tel.msg ~= "" then return D.tel.msg, colors.white end
  if not D.live() then return "Bu cihazin ID'si: " .. os.getComputerID(), colors.gray end
end

function D.startTimer() if not D.timer then D.timer = os.startTimer(D_TICK) end end

-- Periyodik komut; ciz gerekirse true
function D.onTimer()
  D.timer = nil
  if not droneScreen(App.screen) then return false end
  D.sendCmd()
  D.startTimer()
  D.frame = D.frame + 1
  return D.frame % 7 == 0
end

function D.onNet(sender, msg)
  if type(msg) ~= "table" then return false end
  if msg.t == "here" then
    for _, e in ipairs(D.found) do
      if e.id == sender then e.name = msg.name; return App.screen == "dronefind" end
    end
    D.found[#D.found + 1] = { id = sender, name = msg.name }
    return App.screen == "dronefind"
  elseif msg.t == "tel" and sender == D.cfg.drone then
    D.tel, D.telAt = msg, now()
    local p = msg.pos
    if type(p) == "table" and type(p.x) == "number" then
      D.pos = { x = math.floor(p.x + 0.5), y = math.floor((p.y or msg.alt or 0) + 0.5), z = math.floor(p.z + 0.5) }
      D.posAt = now()
    end
    if msg.name and msg.name ~= D.cfg.name then D.cfg.name = msg.name; D.save() end
    if D.follow == nil and msg.mode == "travel" and msg.goal == "follow" then
      D.follow = { since = now(), sentAt = 0 }   -- telefon yeniden acildi, takip suruyor
    end
    return droneScreen(App.screen)
  end
  return false
end

-- Klavye (drone ekranlarinda); islendiyse true. Sadece ekrandaki dugmelerin kisayollari.
function D.onKey(k, rep)
  if App.screen == "dronemore" then
    if DKEY[k] then if not rep then D.press(k) end; return true end
    if DMORE[k] then if not rep then D.act(DMORE[k]) end; return true end
  elseif App.screen == "drone" then
    if DMAIN[k] then if not rep then D.act(DMAIN[k]) end; return true end
  end
  return false
end

App.dronePos = function() return D.pos end
App.droneLive = function() return D.live() end
App.openDrone = function() D.open() end

---------------------------------------------------------------- ana cizim
local TABS = {
  { id = "ekip", label = "EKIP" },
  { id = "harita", label = "HARITA" },
  { id = "liste", label = "LISTE" },
  { id = "uyari", label = "!" },
}

local function connText()
  if connected() then
    local age = now() - Net.statusAt
    if age > 2 * REFRESH + 1 then return dur(age), colors.orange end
    return "BAGLI", colors.lime
  elseif Net.ctl then return "KOPUK", colors.red end
  if not Net.modem then return "MODEM YOK", colors.red end
  if Net.searchSince and now() - Net.searchSince > HELLO_SLOW then return "YOK", colors.lightGray end
  return "ARIYOR", colors.orange
end

-- mid (istege bagli): sag yazinin hemen soluna konan kisa yazi (orn. saat)
local function drawHeader(title, right, rightCol, mid)
  fillLine(1, colors.gray)
  local x = 1
  if App.screen ~= "home" then x = btn(1, 1, "<", colors.lightGray, colors.black, back) + 1 end
  if not right and App.screen ~= "storage" then right, rightCol = connText() end
  local rx = W - (right and #right + 1 or 0)   -- baslik bu sutundan once bitmeli
  if mid then
    rx = rx - #mid - 1
    text(rx + 1, 1, mid, colors.white, colors.gray)
  end
  text(x, 1, fit(title, rx - x), colors.yellow, colors.gray)
  if right then text(W - #right + 1, 1, right, rightCol, colors.gray) end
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
    local fn
    if tb.id == "harita" then fn = function() openMap() end
    else fn = function() App.tab, App.stack, App.cursor = tb.id, {}, nil end end
    x = btn(x, 2, " " .. label .. " ", bg, fg, fn)
    if x > W then break end
  end
end

---------------------------------------------------------------- drone ekrani
local function pageDroneFind()
  R({ T(" Bu cihazin ID'si: " .. os.getComputerID(), colors.lightGray) })
  if not Net.modem then
    para("Modem yok! Pocket'a kablosuz ya da ender modem takin.", colors.red, nil, 1)
    return
  end
  if #D.found == 0 then
    if now() - D.findAt < 3 then R({ T(" Araniyor...", colors.yellow) })
    else
      para("Drone bulunamadi. Drone bilgisayarinda 'drone' calisiyor mu? Kurulumda kumanda ID'leri girildiyse bu cihazin ID'si listede mi? Uzak mesafe icin iki tarafta da ender modem olmali.", colors.red, nil, 1)
    end
  else
    header("BULUNANLAR")
  end
  for _, e in ipairs(D.found) do
    local id, name = e.id, e.name
    R({ T(" " .. fit(tostring(name or "drone") .. " #" .. id, W - 2), colors.white) }, function()
      D.pick(id, name)
      App.screen = "drone"
    end)
  end
  blank()
  button("TEKRAR ARA", colors.lightGray, D.find)
  if D.cfg.drone then
    button("GERI (" .. tostring(D.cfg.name or "drone") .. " #" .. D.cfg.drone .. ")", colors.lightGray, function() App.screen = "drone" end)
  end
end

-- Buyuk dugme: w x h kutu, ortada etiket, altta (varsa) kisayol
local function bigBtn(x, y, w, h, label, hint, bg, fg, fn)
  local function center(s) local p = math.max(0, math.floor((w - #s) / 2)); return padr(string.rep(" ", p) .. s, w) end
  local ly = y + math.floor((h - 1) / 2)
  if hint and h >= 3 then ly = y + math.floor((h - 2) / 2) end
  for r = y, y + h - 1 do
    local s = (r == ly and label) or (hint and r == ly + 1 and hint) or ""
    text(x, r, center(s), (r == ly) and (fg or colors.black) or colors.gray, bg)
  end
  buttons[#buttons + 1] = { x1 = x, x2 = x + w - 1, y = y, y2 = y + h - 1, fn = fn }
end

-- Basili tutulan tus (2 satir): ustte etiket, altta klavye tusu
local function holdBtn(x, y, w, label, keyName, hint)
  local k = keys[keyName]
  local on = k and D.held[k]
  local bg = on and colors.yellow or colors.lightGray
  local function center(s) local p = math.max(0, math.floor((w - #s) / 2)); return padr(string.rep(" ", p) .. s, w) end
  text(x, y, center(label), colors.black, bg)
  text(x, y + 1, center(hint), on and colors.black or colors.gray, bg)
  if k then buttons[#buttons + 1] = { x1 = x, x2 = x + w - 1, y = y, y2 = y + 1, hold = k } end
end

local function titleBar(y, s)
  fillLine(y, colors.gray)
  text(1, y, " " .. s, colors.yellow, colors.gray)
end

-- Ust kisim: durum satiri (y=2)
local function droneStatus(y)
  local tel = D.tel
  if not D.live() then
    text(1, y, fit(tel and (" Baglanti koptu (" .. dur(now() - D.telAt) .. ")") or " Drone'a baglaniliyor...", W),
      tel and colors.red or colors.yellow)
    return
  end
  local x = 1
  local st = tel.armed and " HAVADA " or " YERDE "
  text(x, y, st, colors.black, tel.armed and colors.lime or colors.lightGray); x = x + #st + 1
  local md = D_MODES[tel.mode] or tostring(tel.mode or "?")
  if tel.mode == "travel" then md = D_GOALS[tel.goal or ""] or md end
  if tel.mode ~= "manuel" or tel.armed then text(x, y, fit(md, W - x + 1), colors.white) end
end

local function drawDrone()
  local live = D.live()
  drawHeader("DRONE " .. tostring(D.cfg.name or "#" .. tostring(D.cfg.drone)), live and "BAGLI" or "YOK",
    live and colors.lime or colors.red)
  droneStatus(2)
  -- uzaklik (buyuk, belirgin)
  local l1, l2, col = D.distText()
  fillLine(3, col); fillLine(4, col)
  text(math.max(1, math.floor((W - #l1) / 2) + 1), 3, fit(l1, W), colors.black, col)
  text(math.max(1, math.floor((W - #l2) / 2) + 1), 4, fit(l2, W), colors.black, col)
  if D.pos and M.me then buttons[#buttons + 1] = { x1 = 1, x2 = W, y = 3, y2 = 4, fn = function() openNav({ kind = "drone" }) end } end
  local m, mc = D.message()
  if m then text(1, 5, "> " .. fit(m, W - 2), mc) end

  titleBar(7, "CAGIR")
  bigBtn(1, 8, 13, 3, "KONUMUMA", "(C)", colors.cyan, nil, function() D.act("call") end)
  local fol = D.following()
  bigBtn(15, 8, 12, 3, fol and "TAKIPTE" or "PESIME", "(P)", fol and colors.yellow or colors.cyan, nil,
    function() D.act("follow") end)
  bigBtn(1, 12, W, 3, "EVE GONDER", "(H)", colors.orange, nil, function() D.act("home") end)
  local armed = live and D.tel.armed
  bigBtn(1, 16, 13, 2, armed and "IN (T)" or "KALK (T)", nil, colors.lime, nil, function() D.act("arm") end)
  bigBtn(15, 16, 12, 2, "ACIL 2x (K)", nil, colors.red, nil, function() D.act("kill") end)
  fillLine(H - 1, colors.black)
  bigBtn(1, H - 1, W, 2, "...  DIGER (M)", nil, colors.lightGray, nil, function() App.screen = "dronemore" end)
end

-- "..." paneli: elle kumanda ve ayarlar
local function drawDroneMore()
  local live = D.live()
  drawHeader("DRONE: DIGER", live and "BAGLI" or "YOK", live and colors.lime or colors.red)
  local tel = D.tel
  if live then
    text(1, 2, fit(string.format(" Irtifa %.0f  Vz %+.1f  Ileri %s", tel.alt or 0, tel.vz or 0,
      tel.vf and string.format("%+.0f", tel.vf) or "-"), W), colors.lightGray)
  else
    droneStatus(2)
  end
  local m, mc = D.message()
  if m then text(1, 3, "> " .. fit(m, W - 2), mc) end
  titleBar(4, "ELLE KUMANDA (basili tut)")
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
  titleBar(14, "AYARLAR")
  local function row(y, label, bg, fn)
    text(1, y, padr(" " .. label, W), colors.black, bg)
    buttons[#buttons + 1] = { x1 = 1, x2 = W, y = y, fn = fn }
  end
  local auto = live and tel.mode == "auto"
  row(15, "G  OTOPILOT " .. (auto and "(ACIK)" or "(nav table)"), auto and colors.yellow or colors.lightBlue,
    function() D.act("auto") end)
  row(16, "J  DRONUN YERI = EV", colors.lightGray, function() D.act("sethome") end)
  row(17, "L  UCUS KAYDI AC/KAPA", colors.lightGray, function() D.act("log") end)
  row(18, "R  DRONE DEGISTIR", colors.lightGray, function() App.screen = "dronefind"; D.find() end)
  text(1, H, fit(" Bu cihazin ID'si: " .. os.getComputerID(), W), colors.gray)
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
  local msub = M.me and ("sen: " .. key(M.me)) or "GPS yok"
  msub = msub .. "  " .. PM.count .. " chunk"
  big("1 HARITA", msub, colors.cyan, function() openMap() end, colors.black)
  local sub, subCol = "kontrolcu araniyor...", colors.gray
  local s = S()
  if not Net.modem then sub, subCol = "modem yok", colors.red
  elseif s and connected() then
    local on, n = 0, 0
    for _, t in ipairs(s.turtles) do if t.online then on = on + 1 end end
    for _, a in ipairs(s.alerts) do if not a.acked and a.sev ~= "info" then n = n + 1 end end
    sub = ("%d/%d turtle, %s"):format(on, #s.turtles, n > 0 and (n .. " uyari") or "sorun yok")
    subCol = n > 0 and colors.red or colors.black
  elseif Net.ctl then sub, subCol = "kontrolcu #" .. Net.ctl .. " cevap vermiyor", colors.red
  elseif s then sub = "son veri " .. dur(now() - Net.statusAt) .. " once"
  elseif Net.searchSince and now() - Net.searchSince > HELLO_SLOW then sub = "kontrolcu yok" end
  big("2 MADENCI TAKIP", sub, colors.lime, function() App.screen, App.stack = "hive", {} end, subCol)
  big("3 DEPO DURUMU", "doluluk", colors.lightBlue, function() App.screen = "storage"; storageRefresh() end, colors.black)
  local dsub, dcol = "drone sec", colors.black
  if D.cfg.drone then
    dsub = tostring(D.cfg.name or "drone") .. " #" .. D.cfg.drone
    local rt = route(M.me, D.pos)
    if D.follow then dsub, dcol = "TAKIPTE" .. (rt and (" " .. rt.dist .. " blok") or ""), colors.black
    elseif rt then dsub = dsub .. " " .. rt.dist .. " blok " .. SECTOR_S[sectorOf(rt.ang) + 1] end
  end
  big("4 DRONE", dsub, colors.orange, D.open, dcol)
  big("Q CIKIS", "", colors.lightGray, function() App.running = false end)
  -- oyun ici saat (ana dongu 0.5 sn'de bir yeniden cizdigi icin canli akar)
  if y < H then
    local t = os.time("ingame")
    local night = t >= 19 or t < 5   -- yaklasik canavar dogma saatleri
    local clock = "SAAT " .. textutils.formatTime(t, true) .. " GUN " .. os.day("ingame")
    text(2, y, fit(clock, W - 9), colors.white)
    local tag = night and "GECE" or "GUNDUZ"
    text(W - #tag, y, tag, night and colors.orange or colors.yellow)
  end
  text(1, H, fit("Madencilere komut gitmez.", W), colors.gray)
end

local function syncText()
  if PM.diskFull then return "DISK DOLU", colors.red end
  if not connected() then
    local t, c = connText()
    return t, c
  end
  local n = 0
  for _ in pairs(PM.want) do n = n + 1 end
  if n > 0 then return "senk " .. n, colors.yellow end
  return PM.count .. "ch", colors.lime
end

local function draw()
  buttons = {}
  App.mapRect = nil
  term.setCursorBlink(false)
  if App.screen == "home" then drawHome(); return end
  term.setBackgroundColor(colors.black)
  term.clear()
  rows = {}
  if App.screen == "drone" then drawDrone(); return end
  if App.screen == "dronemore" then drawDroneMore(); return end
  if App.screen == "dronefind" then
    drawHeader("DRONE SEC", "", colors.gray)
    pageDroneFind()
    drawList(2, H)
    return
  end
  if App.screen == "storage" then
    drawHeader("DEPO DURUMU")
    pageStorage()
    drawList(2, H)
    return
  end
  if App.screen == "map" then
    local st, sc = syncText()
    drawHeader("HARITA  K^", st, sc, textutils.formatTime(os.time("ingame"), true))
    drawMapScreen()
    return
  end
  if App.screen == "target" then
    drawHeader("HEDEF SEC")
    pageTarget()
    drawList(2, H)
    return
  end
  if App.screen == "nav" then
    drawHeader("YOL TARIFI")
    drawNav()
    return
  end
  if App.screen == "wpedit" then
    drawHeader(App.wpEdit.id and "KONUM DUZENLE" or "YENI KONUM")
    drawWpEdit()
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
      para("Madenci sistemi (hivemind) kurulu degilse bu bolum bos kalir; harita, depo ve drone yine calisir.", colors.lightGray, nil, 1)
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
  else
    if App.tab == "ekip" then pageTeams()
    elseif App.tab == "liste" then pageTurtles()
    elseif App.tab == "uyari" then pageAlerts() end
  end
  drawList(3, H)
end

---------------------------------------------------------------- ag olaylari / periyodik isler
local function onMapScreen() return App.screen == "map" or App.screen == "nav" or App.screen == "wpedit" end

local function pumpSync(t)
  if not connected() then return end
  if PM.pending and t - PM.pending.at < 5 then return end
  PM.pending = nil
  local c = syncCenter()
  local ccx, ccz = math.floor(c.x / 16), math.floor(c.z / 16)
  local best, bd
  for k in pairs(PM.want) do
    local cx, cz = kparse(k)
    if cx then
      local d = math.max(math.abs(cx - ccx), math.abs(cz - ccz))
      if (not PM.skip[k] or d <= 3) and (not bd or d < bd) then best, bd = k, d end
    else
      PM.want[k] = nil
    end
  end
  if best then
    local cx, cz = kparse(best)
    local ch = PM.chunks[best]
    PM.pending = { k = best, at = t }
    ask({ t = "v_chunk", cx = cx, cz = cz, since = ch and ch.stamp or 0 })
  end
end

local function onNet(sender, msg)
  if type(msg) ~= "table" then return false end
  if msg.t == "v_hello" then
    if msg.ver == nil then return false end   -- baska bir cep bilgisayarinin aramasi, kontrolcu cevabi degil
    if not Net.ctl or not connected() then Net.ctl = sender end
    if sender == Net.ctl then Net.lastReply = now() end
    return true
  end
  if sender ~= Net.ctl then return false end
  Net.lastReply = now()
  if msg.t == "v_status" then
    indexStatus(msg)
    Net.status, Net.statusAt = msg, now()
    if now() - Net.statusSaved > 30 then Net.statusSaved = now(); pcall(saveStatus) end
    return true
  elseif msg.t == "v_index" then
    PM.indexPending = nil
    PM.indexNow = msg.now or PM.indexNow
    for _, e in ipairs(msg.list or {}) do
      local ch = PM.chunks[e.k]
      if not ch or (ch.stamp or 0) < e.s then PM.want[e.k] = true end
    end
    if msg.styles then
      PM.styles, PM.stylesAt = msg.styles, now()
      local f = fs.open(fs.combine(MAP_DIR, "styles.db"), "w")
      if f then f.write(textutils.serialize(PM.styles)); f.close() end
    end
    pumpSync(now())
    return App.screen == "map"
  elseif msg.t == "v_chunk" then
    if PM.pending and PM.pending.k == msg.k then PM.pending = nil end
    PM.want[msg.k] = nil
    PM.merge(msg, syncCenter())
    pumpSync(now())
    return onMapScreen()
  end
  return false
end

local function tick()
  local t = now()
  if not Net.modem then return end
  D.tick()
  if not connected() then
    if Net.ctl and t - Net.lastReply > 2 * LOST_AFTER then Net.ctl = nil end
    -- kontrolcu uzun suredir yoksa (madenci sistemi kurulmamis olabilir) seyrek ara
    Net.searchSince = Net.searchSince or t
    local every = (t - Net.searchSince > HELLO_SLOW) and 15 or 3
    if t - Net.lastHello >= every then
      Net.lastHello = t
      rednet.broadcast({ t = "v_hello" }, VIEW_PROTO)
    end
  else
    Net.searchSince = nil
  end
  if not Net.ctl then return end
  if App.screen ~= "storage" and t - Net.statusSent >= REFRESH then
    Net.statusSent = t
    ask({ t = "v_status" })
  end
  -- harita esitleme: haritadayken sik, degilse seyrek
  local every = onMapScreen() and 2 or 6
  if (not PM.indexPending or t - PM.indexSent > 8) and t - PM.indexSent >= every then
    PM.indexSent = t
    PM.indexPending = ask({ t = "v_index", since = PM.indexNow > 0 and (PM.indexNow - 3000) or 0,
      styles = t - PM.stylesAt > 60 or nil })
  end
  pumpSync(t)
end

---------------------------------------------------------------- girdi
local function onKey(k)
  if App.screen == "wpedit" then wpKey(k); return end
  if k == keys.backspace then back(); return end
  if App.screen == "hive" and k == keys.tab then
    local order = { "ekip", "liste", "uyari" }
    for i, id in ipairs(order) do
      if id == App.tab then App.tab = order[i % #order + 1]; break end
    end
    App.stack, App.cursor = {}, nil
    return
  end
  if App.screen == "map" then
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
  if droneScreen(App.screen) then return end
  if App.screen == "wpedit" then wpType(c); return end
  if App.screen == "home" then
    if c == "1" then openMap()
    elseif c == "2" then App.screen, App.stack = "hive", {}
    elseif c == "3" then App.screen = "storage"; storageRefresh()
    elseif c == "4" then D.open()
    elseif c == "q" then App.running = false end
    return
  end
  if App.screen == "storage" or App.screen == "dronefind" then
    if c == "r" then
      if App.screen == "storage" then storageRefresh() else D.find() end
    end
    return
  end
  if App.screen == "hive" and c >= "1" and c <= "4" then
    local id = TABS[tonumber(c)].id
    if id == "harita" then openMap() else App.tab, App.stack, App.cursor = id, {}, nil end
    return
  end
  if App.screen == "map" then
    if c == "+" or c == "=" then M.dy = M.dy + 1
    elseif c == "-" then M.dy = M.dy - 1
    elseif c == "z" then M.s = (M.s == 1 and 2) or (M.s == 2 and 4) or 1
    elseif c == "b" then M.center, M.panX, M.panZ, M.dy = "me", 0, 0, 0
    elseif c == "h" then openTarget()
    elseif c == "k" then openWpEdit()
    elseif c == "y" then openNav() end
  end
end

local function hit(x, y)
  for i = #buttons, 1, -1 do
    local b = buttons[i]
    if y >= b.y and y <= (b.y2 or b.y) and x >= b.x1 and x <= b.x2 then return b end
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
    if ev[4] == DRONE_PROTO then return D.onNet(ev[2], ev[3]) end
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
    if b and b.hold then
      if D.touchKey then D.release(D.touchKey) end
      D.touchKey = b.hold
      D.press(b.hold)
    elseif b and b.fn then b.fn() end
  elseif e == "mouse_drag" then
    local x, y = ev[3], ev[4]
    if M.press then
      local dx, dy = x - M.press.x, y - M.press.y
      if dx ~= 0 or dy ~= 0 then
        M.panX, M.panZ = M.panX - dx * M.s, M.panZ - dy * M.s
        M.press, M.dragged = { x = x, y = y }, true
      end
    else
      App.dragY = App.dragY or y
      if y ~= App.dragY then scrollBy(App.dragY - y); App.dragY = y end
    end
  elseif e == "mouse_up" then
    local x, y = ev[3], ev[4]
    App.dragY = nil
    if D.touchKey then D.release(D.touchKey); D.touchKey = nil end
    if M.press then
      local tap = not M.dragged
      M.press = nil
      if tap and inMap(x, y) then mapTap(x, y) end
    end
  elseif e == "mouse_scroll" then
    if App.screen == "map" then M.dy = M.dy - ev[2]
    else scrollBy(ev[2]) end
  elseif e == "key" then
    if droneScreen(App.screen) and D.onKey(ev[2], ev[3]) then return true end
    onKey(ev[2])
  elseif e == "key_up" then
    if not D.held[ev[2]] then return false end
    D.release(ev[2])
  elseif e == "peripheral" or e == "peripheral_detach" then
    Net.modem = openModems()
  elseif e == "char" then
    onChar(ev[2])
  elseif e == "paste" then
    if App.screen ~= "wpedit" then return false end
    for c in tostring(ev[2]):gmatch(".") do wpType(c) end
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
    local prev = App.screen
    if ev[1] == "timer" and ev[2] == timer then
      tick()
      timer = os.startTimer(0.5)
    elseif ev[1] == "timer" and ev[2] == D.timer then
      redraw = D.onTimer()
    elseif ev[1] == "pocket_gps" then
      redraw = App.screen ~= "storage" and App.screen ~= "dronefind"
    else
      redraw = handle(ev)
    end
    if droneScreen(prev) and not droneScreen(App.screen) then D.leave() end
    if prev == "dronemore" and App.screen ~= "dronemore" then D.releaseAll() end
    if droneScreen(App.screen) then D.startTimer() end
    if redraw ~= false then draw() end
  end
  D.leave()
end

-- GPS ayri gorevde (gps.locate beklerken diger olaylari yutmasin). Yurudukce yonunu de hesaplar.
local function gpsLoop()
  while true do
    local fast = onMapScreen() or droneScreen(App.screen) or D.follow ~= nil
    local x, y, z = gps.locate(fast and 0.5 or 1)
    if x then
      local p = { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
      local t = now()
      M.me, M.meAt = p, t
      local h = M.hist
      h[#h + 1] = { x = x, z = z, t = t }
      while #h > 0 and t - h[1].t > 8 do table.remove(h, 1) end
      local o = h[1]
      if o and (x - o.x) ^ 2 + (z - o.z) ^ 2 >= 4 then
        M.heading, M.headingAt = angleOf(x - o.x, z - o.z), t
      end
      os.queueEvent("pocket_gps")
    end
    os.sleep(fast and 0.5 or 3)
  end
end

-- Modem yoksa da acilir (harita diskten); modem takilinca kendiliginden baglanir
Net.modem = openModems()
PM.load()
D.load()
WP.load()

parallel.waitForAny(mainLoop, gpsLoop)

term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
