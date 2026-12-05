-- Monitor kontrol paneli (dokunmatik).
--
-- Ana ekran: solda harita, sagda secili ekibin karti: durum, ilerleme, tek buyuk BASLAT / DURDUR
-- dugmesi (otomatik kazi), ekibe ait uyarilar ve turtle listesi.
-- Ust bar: ekip sekmeleri + [+ YENI] [MENU] ve uyari sayaci.
-- Elle kontrol (deploy, tek rota, duraklat...) ekip kartindaki ELLE menusundedir.
-- Ekip karakola donunce sefer raporu (skor tablosu) kendiliginden acilir.
-- Klavye gerektiren her sey (isim, sayi) monitorde acilan dokunmatik klavyeyle girilir.
local U = require("lib.util")
local cfg = require("lib.config")
local Map = require("lib.map")
local Blocks = require("lib.blocks")
local R3 = require("lib.render3d")
local Score = require("lib.score")
local Watch = require("lib.watch")

local P = {
  selName = nil, sub = nil, y = nil, follow = true, panX = 0, panZ = 0,
  buttons = {}, mon = nil, ctl = nil, stack = {}, flashMsg = nil, flashUntil = 0,
}

local DARK = {
  [colors.brown] = true, [colors.blue] = true, [colors.purple] = true, [colors.red] = true,
  [colors.black] = true, [colors.gray] = true, [colors.green] = true, [colors.magenta] = true,
}
local SLOT_CHAR = { leader = "@", L1 = "<", L2 = "<", L3 = "<", R1 = ">", R2 = ">", R3 = ">", M = "M", S1 = "s", S2 = "s" }
local STATE_COLOR = {
  idle = colors.lightGray, ready = colors.cyan, deploying = colors.yellow, mining = colors.lime,
  paused = colors.orange, recalling = colors.magenta, parked = colors.white, error = colors.red,
}

local function hex(c) return string.format("%x", math.floor(math.log(c) / math.log(2) + 0.5)) end
local floor = math.floor
local function fgFor(bg) return DARK[bg] and colors.white or colors.black end

---------------------------------------------------------------- cizim yardimcilari
local function btn(x, y, label, bg, fn)
  local mon = P.mon
  mon.setCursorPos(x, y)
  mon.setBackgroundColor(bg)
  mon.setTextColor(fgFor(bg))
  mon.write(label)
  if fn then P.buttons[#P.buttons + 1] = { x1 = x, x2 = x + #label - 1, y = y, fn = fn, label = label } end
  mon.setBackgroundColor(colors.black)
  return x + #label + 1
end

local function text(x, y, s, fg, maxw, bg)
  local mon = P.mon
  s = tostring(s)
  if maxw then s = s:sub(1, math.max(0, maxw)) end
  mon.setCursorPos(x, y)
  mon.setBackgroundColor(bg or colors.black)
  mon.setTextColor(fg or colors.white)
  mon.write(s)
  mon.setBackgroundColor(colors.black)
end

local function pad(s, w)
  s = tostring(s)
  if #s >= w then return s:sub(1, w) end
  return s .. string.rep(" ", w - #s)
end

-- Dugmeleri soldan saga diz, sigmayan alt satira gecsin.
-- items: { {label=, bg=, fn=} | {label=, text=true, fg=} }  -> satirlar
local function flow(items, x0, xmax)
  local rows, row, x = {}, {}, x0
  for _, it in ipairs(items) do
    local w = #it.label
    if #row > 0 and x + w - 1 > xmax then rows[#rows + 1] = row; row = {}; x = x0 end
    row[#row + 1] = { x = x, it = it }
    x = x + w + 1
  end
  if #row > 0 then rows[#rows + 1] = row end
  return rows
end

local function drawFlow(rows, y0)
  for i, row in ipairs(rows) do
    for _, c in ipairs(row) do
      if c.it.text then text(c.x, y0 + i - 1, c.it.label, c.it.fg or colors.white)
      else btn(c.x, y0 + i - 1, c.it.label, c.it.bg or colors.lightGray, c.it.fn) end
    end
  end
  return y0 + #rows
end

-- Metni w genisligindeki satirlara bol
local function wrap(s, w)
  local lines, cur = {}, ""
  w = math.max(4, w)
  for word in tostring(s):gmatch("%S+") do
    while #word > w do
      if cur ~= "" then lines[#lines + 1] = cur; cur = "" end
      lines[#lines + 1] = word:sub(1, w)
      word = word:sub(w + 1)
    end
    if cur == "" then cur = word
    elseif #cur + 1 + #word > w then lines[#lines + 1] = cur; cur = word
    else cur = cur .. " " .. word end
  end
  if cur ~= "" then lines[#lines + 1] = cur end
  return lines
end

-- Dolu/bos cubuk (arka plan renkleriyle)
local function meter(x, y, w, frac, col, back)
  if w <= 0 then return end
  frac = math.max(0, math.min(1, frac or 0))
  local n = math.floor(frac * w + 0.5)
  P.mon.setCursorPos(x, y)
  P.mon.blit(string.rep(" ", w), string.rep("0", w), string.rep(hex(col), n) .. string.rep(hex(back or colors.gray), w - n))
end

-- Ortalanmis genis dugme
local function bigBtn(x, y, w, label, bg, fn)
  if #label < w then
    local left = math.floor((w - #label) / 2)
    label = string.rep(" ", left) .. label .. string.rep(" ", w - #label - left)
  end
  btn(x, y, label:sub(1, w), bg, fn)
end

function P.flash(msg)
  P.flashMsg = tostring(msg)
  P.flashUntil = U.now() + 6
  if P.ctl then P.ctl.log("Panel: " .. P.flashMsg) end
end

-- ok, err donduren bir cagriyi calistir, hatayi goster
local function try(ok, err)
  if not ok then P.flash(err or "hata") end
  return ok
end

---------------------------------------------------------------- modal yigini
function P.push(m) P.stack[#P.stack + 1] = m end
function P.pop() P.stack[#P.stack] = nil end
function P.clearModals() P.stack = {} end

-- Menu: m.items() -> { {label=, fn=, bg=, fg=} ... } (fn yoksa sadece yazi)
local function drawMenu(m, W, H)
  local items = m.items()
  local y0 = 3
  -- alt dugme satirlari (GERI her zaman ilk; dar ekranda alt satira kayar)
  local function navItems(pages)
    local nav = { { label = m.backLabel or " GERI ", bg = colors.red, fn = m.back or P.pop } }
    if pages > 1 then
      nav[#nav + 1] = { label = " < ", bg = colors.lightGray, fn = function() m.page = math.max(1, (m.page or 1) - 1) end }
      nav[#nav + 1] = { label = (m.page or 1) .. "/" .. pages, text = true }
      nav[#nav + 1] = { label = " > ", bg = colors.lightGray, fn = function() m.page = math.min(pages, (m.page or 1) + 1) end }
    end
    for _, b in ipairs(m.buttons or {}) do nav[#nav + 1] = { label = b.label, bg = b.bg or colors.cyan, fn = b.fn } end
    return flow(nav, 2, W - 1)
  end
  local navRows = #navItems(2)
  local per = math.max(1, H - y0 - navRows)
  local pages = math.max(1, math.ceil(#items / per))
  m.page = math.min(m.page or 1, pages)
  -- yer varsa dugmeler arasinda bos satir (dokunmasi kolay olsun)
  local nb = 0
  for _, it in ipairs(items) do if it.fn then nb = nb + 1 end end
  local spaced = pages == 1 and nb > 1 and (#items + nb) <= per
  local y = y0 - 1
  for i = 1, per do
    local it = items[(m.page - 1) * per + i]
    if not it then break end
    y = y + 1
    if spaced and it.fn and i > 1 and items[i - 1].fn then y = y + 1 end
    if it.fn then btn(2, y, pad(it.label, W - 3), it.bg or colors.lightGray, it.fn)
    else text(2, y, it.label, it.fg or colors.white, W - 2, it.bg) end
  end
  local rows = navItems(pages)
  drawFlow(rows, H - #rows + 1)
end

function P.menu(title, items, opts)
  local m = opts or {}
  m.title = title
  m.items = type(items) == "function" and items or function() return items end
  P.push(m)
  return m
end

-- Tek secim: options = { {label=, value=, bg=} }
function P.pick(title, options, cb)
  local items = {}
  for _, o in ipairs(options) do
    items[#items + 1] = { label = o.label, bg = o.bg, fn = function() P.pop(); cb(o.value) end }
  end
  if #items == 0 then items[1] = { label = "(secenek yok)", fg = colors.gray } end
  P.menu(title, items, { backLabel = " IPTAL " })
end

-- details: soru altinda gosterilecek aciklama (satirlara bolunur)
function P.confirm(question, cb, details)
  P.menu(question, function()
    local items = {}
    if details then
      local W = P.mon and select(1, P.mon.getSize()) or 40
      for _, l in ipairs(wrap(details, W - 3)) do items[#items + 1] = { label = l, fg = colors.lightGray } end
      items[#items + 1] = { label = "" }
    end
    items[#items + 1] = { label = "EVET", bg = colors.lime, fn = function() P.pop(); cb() end }
    items[#items + 1] = { label = "HAYIR", bg = colors.red, fn = P.pop }
    return items
  end, { backLabel = " IPTAL " })
end

-- Dokunmatik klavye. mode: "text" | "number"
local KEYS_TEXT = { "1234567890", "qwertyuiop", "asdfghjkl_", "zxcvbnm:*.", "-" }
local KEYS_NUM = { "789", "456", "123", "-0" }

function P.prompt(title, init, mode, cb)
  local m = { title = title, value = tostring(init or ""), mode = mode or "text" }
  m.draw = function(_, W, H)
    text(2, 3, pad("> " .. m.value .. "_", W - 2), colors.yellow, W - 2, colors.gray)
    local rows = m.mode == "number" and KEYS_NUM or KEYS_TEXT
    local kw = math.max(1, math.min(3, math.floor((W - 2) / 10) - 1))
    local y = 5
    for _, row in ipairs(rows) do
      local x = 2
      for ch in row:gmatch(".") do
        local label = kw >= 3 and (" " .. ch .. " ") or (kw == 2 and (ch .. " ") or ch)
        x = btn(x, y, label, colors.lightGray, function() m.value = m.value .. ch end)
      end
      y = y + 2
      if y >= H - 1 then break end
    end
    local x = 2
    x = btn(x, H, " <SIL ", colors.orange, function() m.value = m.value:sub(1, -2) end)
    x = btn(x, H, " TEMIZLE ", colors.orange, function() m.value = "" end)
    x = btn(x, H, " IPTAL ", colors.red, P.pop)
    btn(x, H, " TAMAM ", colors.lime, function()
      local v = m.value
      if m.mode == "number" then
        v = tonumber(v)
        if not v then P.flash("Gecerli bir sayi girin"); return end
      end
      P.pop()
      cb(v)
    end)
  end
  P.push(m)
end

---------------------------------------------------------------- yardimci listeler
local function freeTurtles(kind)
  local r = {}
  for _, m in pairs(P.ctl.members) do
    if not m.unit and U.online(m) and (kind == nil or (m.kind == "loader") == (kind == "loader")) then r[#r + 1] = m end
  end
  table.sort(r, function(a, b) return a.id < b.id end)
  return r
end

local function turtleLabel(m)
  return ("#%-4d %-6s F:%-6s %s"):format(m.id, tostring(m.kind), tostring(m.fuel or "?"), m.pos and U.key(m.pos) or "?")
end

local attachMenu   -- asagida tanimlanir (ayarlar menusu kullanir)

---------------------------------------------------------------- ayarlar menusu
local CFG_LABEL = {
  length = "Rota uzunlugu/menzil", spread = "Kol araligi", detourMax = "Damar sapmasi",
  loaderRadius = "Loader yaricapi", veinMax = "Damar max blok", veinRadius = "Damar yaricapi", veinArms = "Damar basina kol",
  veinReach = "Damar menzili", veinTimeout = "Damar zaman asimi", stepTimeout = "Adim zaman asimi",
  fuelMargin = "Yakit payi", loaderFuelMin = "Loader yakit esigi", feedCount = "Aktarim miktari",
  helperDist = "Yardimci mesafe", offlineGrace = "Cevrimdisi bekleme",
  layerGap = "Katman araligi", maxLag = "Max adim farki", lookAhead = "Damarda ileri bakis",
  minerFeedMin = "Miner besleme esigi",
}

local function originMenu(e)
  local ctl = P.ctl
  P.menu("Baslangic: " .. e.name, {
    { label = "LIDERIN SU ANKI KONUMU", bg = colors.lime, fn = function() P.pop(); try(ctl.originFromLeader(e)) end },
    { label = "ELLE GIR (x y z)", bg = colors.cyan, fn = function()
      P.pop()
      local o = e.origin or {}
      P.prompt("Baslangic X", o.x, "number", function(x)
        P.prompt("Baslangic Y", o.y, "number", function(y)
          P.prompt("Baslangic Z", o.z, "number", function(z)
            try(ctl.setOrigin(e, { x = x, y = y, z = z }))
          end)
        end)
      end)
    end },
    { label = "TEMIZLE (deploy'da lider konumu)", bg = colors.orange, fn = function() P.pop(); try(ctl.setOrigin(e, nil)) end },
  })
end

function P.settings(e)
  local ctl = P.ctl
  P.menu("Ayarlar: " .. e.name, function()
    local items = {}
    local locked = function(k) return ctl.lockedKey(e, k) end
    local o = e.origin and U.key(e.origin) or "(lider konumu)"
    local inSwarm = getmetatable(e) ~= ctl.Swarm and e.parent
    local function tag(k) local w = locked(k); return w and ("  (" .. w .. ")") or "" end
    items[#items + 1] = { label = "Karakol: " .. tostring(e.outpost or "-") .. (inSwarm and "  (suruden)" or ""),
      fn = not inSwarm and function() attachMenu(e) end or nil, fg = colors.gray }
    items[#items + 1] = { label = "Baslangic: " .. o .. tag("origin"),
      fn = not locked("origin") and function() originMenu(e) end or nil, fg = colors.gray }
    items[#items + 1] = { label = "Yon: " .. U.dirName(e.heading) .. tag("heading"),
      fn = not locked("heading") and function()
        P.pick("Rota yonu", {
          { label = "KUZEY (north, -z)", value = 0 }, { label = "DOGU (east, +x)", value = 1 },
          { label = "GUNEY (south, +z)", value = 2 }, { label = "BATI (west, -x)", value = 3 },
        }, function(d) try(ctl.setHeading(e, d)) end)
      end or nil, fg = colors.gray }
    local keys = {}
    for k in pairs(e.cfg) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local lk = locked(k)
      items[#items + 1] = {
        label = ("%-20s %s%s"):format(CFG_LABEL[k] or k, tostring(e.cfg[k]), lk and ("  (" .. lk .. ")") or ""),
        fg = colors.gray,
        fn = not lk and function()
          P.prompt((CFG_LABEL[k] or k) .. " (" .. k .. ")", e.cfg[k], "number", function(v) try(ctl.setCfg(e, k, v)) end)
        end or nil,
      }
    end
    if not inSwarm then
      items[#items + 1] = { label = "" }
      items[#items + 1] = { label = "EKIBI SIL", bg = colors.red, fn = function()
        P.confirm(e.name .. " silinsin mi?", function()
          if try(ctl.delete(e)) then P.selName, P.sub = nil, nil; P.clearModals() end
        end, "Turtle'lar bosa cikar; harita ve skorlar korunur.")
      end }
    end
    return items
  end)
end

---------------------------------------------------------------- karakollar
local DIR_OPTS = {
  { label = "KUZEY (north, -z)", value = 0 }, { label = "DOGU (east, +x)", value = 1 },
  { label = "GUNEY (south, +z)", value = 2 }, { label = "BATI (west, -x)", value = 3 },
}

-- Koordinat sec: elle ya da bir turtle'in su anki konumu
local function pickCoords(title, init, cb)
  P.menu(title, {
    { label = "ELLE GIR (x y z)", bg = colors.cyan, fn = function()
      P.pop()
      init = init or {}
      P.prompt(title .. " X", init.x, "number", function(x)
        P.prompt(title .. " Y", init.y, "number", function(y)
          P.prompt(title .. " Z", init.z, "number", function(z) cb({ x = x, y = y, z = z }) end)
        end)
      end)
    end },
    { label = "BIR TURTLE'IN DURDUGU YER", bg = colors.lime, fn = function()
      P.pop()
      local opts = {}
      for _, m in pairs(P.ctl.members) do
        if m.pos then opts[#opts + 1] = { label = turtleLabel(m), value = m.pos } end
      end
      table.sort(opts, function(a, b) return a.label < b.label end)
      P.pick("Hangi turtle'in konumu?", opts, cb)
    end },
  }, { backLabel = " IPTAL " })
end

local function depthItem(o)
  local ctl = P.ctl
  local cur = o.autoNext or (o.pos.y - 5)
  return { label = ("Otomatik kazi siradaki kat: y=%d  (dokun: ayarla)"):format(cur), bg = colors.lightGray,
    fn = function()
      P.menu("Siradaki kazi kati: y=" .. cur, function()
        return {
          { label = ("Karakolun 5 blok alti: y=%d (varsayilan)"):format(o.pos.y - 5), fg = colors.gray },
          { label = "KATI AYARLA (y yaz)", bg = colors.lime, fn = function()
            P.prompt("Siradaki kat (y)", cur, "number", function(y)
              if try(ctl.outpostResetDepth(o.name, y)) then P.pop() end
            end)
          end },
          { label = "SIFIRLA (5 blok alttan basla)", bg = colors.orange, fn = function()
            P.confirm("Kazi derinligi sifirlansin mi?", function() if try(ctl.outpostResetDepth(o.name)) then P.pop() end end,
              "Bu karakola bagli ekipler bir sonraki BASLAT'ta yine karakolun 5 blok altindan baslar (kazilmis katlardan tekrar gecer).")
          end },
          { label = "Ustteki katlar zaten kaziliysa daha derin bir y yazin;", fg = colors.gray },
          { label = "ekipler bir sonraki BASLAT'ta o kattan baslar.", fg = colors.gray },
        }
      end)
    end }
end

local function outpostEditor(o)
  local ctl = P.ctl
  P.menu("Karakol: " .. o.name, function()
    local users = {}
    for un, u in pairs(ctl.units) do if u.outpost == o.name and not u.parent then users[#users + 1] = un end end
    for sn, sw in pairs(ctl.swarms) do if sw.outpost == o.name then users[#users + 1] = sn end end
    if o.server then
      local on = o.lastSeen and (U.now() - o.lastSeen) < 15
      local st = o.status or {}
      local items = {
        { label = ("Sunucu #%d  %s"):format(o.server, on and "cevrimici" or "CEVRIMDISI"), fg = on and colors.lime or colors.red },
        { label = "Dock: " .. U.key(o.pos) .. "  park yonu: " .. U.dirName(o.dir), fg = colors.lightGray },
        { label = "Zemin (y=" .. (o.pos.y - 1) .. "): " .. (o.floor == false and "kapali" or "sadece dock sutunundan gecilir"),
          fg = colors.lightGray },
        { label = ("Yakit stogu: %s   Genel depo: %s/%s bos slot"):format(tostring(st.fuel or "?"),
          tostring(st.storageFree or "?"), tostring(st.storageSlots or "?")), fg = colors.white },
        { label = ("Bosaltmada bekleyen: %s   Tasinan: %s"):format(tostring(st.pending or "?"), tostring(st.moved or "?")), fg = colors.white },
      }
      if st.warn then items[#items + 1] = { label = "UYARI: " .. st.warn, fg = colors.red } end
      items[#items + 1] = { label = "Noktalar:", fg = colors.yellow }
      for _, p in ipairs(o.points or {}) do
        items[#items + 1] = {
          label = ("  #%d %-7s %s  sandik %s%s"):format(p.id, p.type == "fuel" and "YAKIT" or "BOSALT", U.key(p.pos),
            p.side == "up" and "ustte" or "altta", p.stock and ("  stok " .. p.stock) or ""),
          fg = p.type == "fuel" and ((p.stock or 1) > 0 and colors.yellow or colors.red) or colors.lightBlue,
        }
      end
      items[#items + 1] = { label = "Bagli: " .. (#users > 0 and table.concat(users, ", ") or "-"), fg = colors.lightGray }
      items[#items + 1] = depthItem(o)
      items[#items + 1] = { label = "Ayarlar karakol sunucusunun terminalinden yapilir.", fg = colors.gray }
      return items
    end
    return {
      { label = "Dock: " .. U.key(o.pos) .. "  (degistir)", fn = function()
        pickCoords("Dock", o.pos, function(p) try(ctl.outpostSet(o.name, p, o.dir)) end)
      end },
      { label = "Park sirasi yonu: " .. U.dirName(o.dir) .. "  (degistir)", fn = function()
        P.pick("Park sirasi hangi yone uzansin?", DIR_OPTS, function(d) try(ctl.outpostSet(o.name, o.pos, d)) end)
      end },
      { label = "Bagli: " .. (#users > 0 and table.concat(users, ", ") or "-"), fg = colors.lightGray },
      depthItem(o),
      { label = "Kurulum: dock bos olmali, ALTINA bosaltma sandigi,", fg = colors.gray },
      { label = "USTUNE yakit (komur) sandigi koyun.", fg = colors.gray },
      { label = "SIL", bg = colors.red, fn = function()
        P.confirm(o.name .. " silinsin mi?", function() if try(ctl.outpostDel(o.name)) then P.pop() end end)
      end },
    }
  end)
end

function P.outpostsPage()
  local ctl = P.ctl
  P.menu("Karakollar (dokun: duzenle)", function()
    local items, names = {}, {}
    for n in pairs(ctl.outposts) do names[#names + 1] = n end
    table.sort(names)
    for _, n in ipairs(names) do
      local o = ctl.outposts[n]
      local tag = ""
      if o.server then
        local on = o.lastSeen and (U.now() - o.lastSeen) < 15
        tag = on and ("  [sunucu yakit:" .. tostring(o.status and o.status.fuel or "?") .. "]") or "  [SUNUCU KAPALI]"
      end
      items[#items + 1] = { label = ("K %-12s %s  park:%s%s"):format(n, U.key(o.pos), U.dirName(o.dir), tag), bg = colors.orange,
        fn = function() outpostEditor(o) end }
    end
    if #items == 0 then items[1] = { label = "(karakol yok)", fg = colors.gray } end
    return items
  end, { buttons = { { label = " + YENI KARAKOL ", bg = colors.lime, fn = function()
    local i = 1
    while ctl.outposts["karakol" .. i] do i = i + 1 end
    P.prompt("Karakol adi", "karakol" .. i, "text", function(name)
      pickCoords("Dock koordinati", nil, function(p)
        P.pick("Park sirasi hangi yone uzansin?", DIR_OPTS, function(d)
          try(ctl.outpostSet(name, p, d))
        end)
      end)
    end)
  end } } })
end

attachMenu = function(e)
  local ctl = P.ctl
  local opts = { { label = "(karakol yok - eski davranis: rota basina don)", value = false, bg = colors.gray } }
  local names = {}
  for n in pairs(ctl.outposts) do names[#names + 1] = n end
  table.sort(names)
  for _, n in ipairs(names) do opts[#opts + 1] = { label = n .. "  " .. U.key(ctl.outposts[n].pos), value = n } end
  P.pick("Bagli karakol: " .. e.name, opts, function(v) try(ctl.attach(e, v or nil)) end)
end

---------------------------------------------------------------- atama menusu
function P.assignMenu(u)
  local ctl = P.ctl
  P.menu("Turtle ata: " .. u.name, function()
    local items = {}
    for _, slot in ipairs(u:slotList()) do
      local m = u:member(slot)
      local need = ctl.Unit.IS_LOADER[slot] and "loader" or "miner"
      items[#items + 1] = {
        label = ("%-7s %s"):format(slot, m and turtleLabel(m) or ("-- bos (" .. need .. ")")),
        bg = m and (U.online(m) and colors.lime or colors.red) or colors.lightGray,
        fn = function()
          local opts = {}
          for _, t in ipairs(freeTurtles(need)) do opts[#opts + 1] = { label = turtleLabel(t), value = t } end
          if m then opts[#opts + 1] = { label = "(BOSALT: #" .. m.id .. " cikar)", value = "clear", bg = colors.orange } end
          P.pick(u.name .. " / " .. slot, opts, function(v)
            if v == "clear" then ctl.unassign(m) else try(ctl.assign(u, slot, v)) end
          end)
        end,
      }
    end
    return items
  end, { buttons = { { label = " OTOMATIK DOLDUR ", bg = colors.cyan, fn = function() ctl.fill(u) end } } })
end

-- Suru gruplari: turtle atama + grup ekleme/cikarma (suru durmus olmali)
function P.swarmGroupsMenu(sw)
  local ctl = P.ctl
  P.menu("Suru gruplari: " .. sw.name, function()
    local items = {}
    local gs = sw:groupList()
    items[#items + 1] = { label = "Katmanlar (ustten alta), dokun: turtle ata", fg = colors.gray }
    for i = #gs, 1, -1 do
      local g = gs[i]
      local on, tot = g:onlineCount()
      items[#items + 1] = { label = ("%d %-12s %-10s %d/%d"):format(i, g.name, g.state, on, tot),
        bg = colors.lightBlue, fn = function() P.assignMenu(g) end }
    end
    items[#items + 1] = { label = "" }
    items[#items + 1] = { label = "+ GRUP EKLE", bg = colors.lime, fn = function()
      local opts = {}
      local names = {}
      for n, u in pairs(ctl.units) do if u.kind == "group" and not u.parent then names[#names + 1] = n end end
      table.sort(names)
      for _, n in ipairs(names) do
        local u = ctl.units[n]
        local on, tot = u:onlineCount()
        opts[#opts + 1] = { label = ("%-12s %-10s %d/%d"):format(n, u.state, on, tot), value = n }
      end
      opts[#opts + 1] = { label = "+ YENI GRUP OLUSTUR (bostakilerle doldur)", value = false, bg = colors.cyan }
      P.pick("Eklenecek grup (en uste katman olur)", opts, function(n)
        if n == false then
          P.prompt("Grup adi", ctl.autoName(sw.name .. "-g"), "text", function(name)
            local g, err = ctl.newUnit(name, "group")
            if not try(g, err) then return end
            ctl.fill(g)
            if try(ctl.swarmAddGroup(sw, g.name)) then P.flash(g.name .. " " .. sw.name .. " surusune eklendi") end
          end)
        elseif try(ctl.swarmAddGroup(sw, n)) then
          P.flash(n .. " " .. sw.name .. " surusune eklendi")
        end
      end)
    end }
    items[#items + 1] = { label = "- GRUP CIKAR", bg = colors.orange, fn = function()
      local opts = {}
      for i = #gs, 1, -1 do opts[#opts + 1] = { label = i .. " " .. gs[i].name, value = gs[i].name } end
      P.pick("Cikarilacak grup", opts, function(n)
        P.confirm(n .. " suruden cikarilsin mi?", function()
          if try(ctl.swarmRemoveGroup(sw, n)) then
            if P.sub == n then P.sub = nil end
            P.flash(n .. " suruden cikarildi (bagimsiz grup)")
          end
        end, "Grup turtle'lariyla birlikte bagimsiz olur. Surunun rota ilerlemesi sifirlanir; BASLAT katmanlari yeniden dizer.")
      end)
    end }
    return items
  end)
end

local function assignForEntity(e)
  if getmetatable(e) == P.ctl.Swarm then
    P.swarmGroupsMenu(e)
  else
    P.assignMenu(e)
  end
end

---------------------------------------------------------------- yeni birim
function P.newMenu()
  local ctl = P.ctl
  P.menu("Yeni olustur", {
    { label = "GRUP  (>=1 miner + >=1 loader)", bg = colors.lime, fn = function()
      P.pop()
      P.prompt("Grup adi", ctl.autoName("grup"), "text", function(name)
        local g, err = ctl.newUnit(name, "group")
        if not try(g, err) then return end
        P.selName, P.sub = g.name, nil
        P.assignMenu(g)
      end)
    end },
    { label = "SOLO  (tek miner)", bg = colors.cyan, fn = function()
      P.pop()
      local opts = { { label = "(OTOMATIK: bostaki ilk miner)", value = "auto", bg = colors.cyan } }
      for _, t in ipairs(freeTurtles("miner")) do opts[#opts + 1] = { label = turtleLabel(t), value = t } end
      P.pick("Solo icin miner sec", opts, function(t)
        P.prompt("Solo adi", ctl.autoName("solo"), "text", function(name)
          local u, err = ctl.newUnit(name, "solo")
          if not try(u, err) then return end
          if t == "auto" then
            if ctl.fill(u) == 0 then
              P.flash("Bosta cevrimici miner yok; " .. u.name .. " bos olusturuldu. Turtle acilinca ATA ile atayin")
            end
          else
            try(ctl.assign(u, "leader", t))
          end
          P.selName, P.sub = u.name, nil
        end)
      end)
    end },
    { label = "SURU  (hazir gruplardan, en az 2)", bg = colors.yellow, fn = function()
      P.pop()
      local sel, order = {}, {}
      P.menu("Suruye girecek gruplar (alttan uste)", function()
        local items = {}
        local names = {}
        for n, u in pairs(ctl.units) do if u.kind == "group" and not u.parent then names[#names + 1] = n end end
        table.sort(names)
        for _, n in ipairs(names) do
          local idx
          for i, o in ipairs(order) do if o == n then idx = i end end
          items[#items + 1] = {
            label = (idx and ("[" .. idx .. "] ") or "[ ] ") .. n,
            bg = idx and colors.lime or colors.lightGray,
            fn = function()
              if sel[n] then
                sel[n] = nil
                for i, o in ipairs(order) do if o == n then table.remove(order, i); break end end
              else
                sel[n] = true; order[#order + 1] = n
              end
            end,
          }
        end
        if #items == 0 then items[1] = { label = "(bagimsiz grup yok, once grup olusturun)", fg = colors.gray } end
        return items
      end, { buttons = { { label = " DEVAM ", bg = colors.lime, fn = function()
        if #order < ctl.Swarm.MIN_GROUPS then P.flash("En az " .. ctl.Swarm.MIN_GROUPS .. " grup secin"); return end
        P.pop()
        P.prompt("Suru adi", ctl.autoName("suru"), "text", function(name)
          local sw, err = ctl.newSwarm(name, order)
          if try(sw, err) then P.selName, P.sub = sw.name, nil end
        end)
      end } }, backLabel = " IPTAL " })
    end },
    { label = "OTO-SURU  (bostakileri gruplara bol)", bg = colors.orange, fn = function()
      P.pop()
      P.prompt("Kac grup?", 2, "number", function(n)
        P.prompt("Suru adi", ctl.autoName("suru"), "text", function(name)
          local sw, err = ctl.autoSwarm(name, math.floor(n))
          if try(sw, err) then P.selName, P.sub = sw.name, nil end
        end)
      end)
    end },
  })
end

---------------------------------------------------------------- blok listeleri
local function blockEditor(entry)
  local ctl = P.ctl
  local st = entry and { name = entry.name, list = entry.list, sym = entry.sym, color = entry.color, old = entry.name }
    or { name = "", list = "focus", sym = Blocks.DEFAULT_SYM, color = Blocks.DEFAULT_COLOR }
  local m = { title = entry and ("Blok duzenle: " .. entry.name) or "Yeni blok ekle" }
  m.draw = function(_, W, H)
    local y = 3
    text(2, y, "Blok adi:", colors.lightGray)
    btn(12, y, pad(st.name == "" and "(dokun ve yaz)" or st.name, math.max(10, W - 14)), colors.gray, function()
      P.prompt("Blok adi (ornek: diamond_ore, *iron_ore, create:zinc_ore)", st.name, "text", function(v)
        st.name = Blocks.norm(v)
      end)
    end)
    y = y + 2
    text(2, y, "Liste:", colors.lightGray)
    local x = btn(12, y, " FOCUS ", st.list == "focus" and colors.lime or colors.gray, function() st.list = "focus" end)
    x = btn(x, y, " GOOD TO HAVE ", st.list == "good" and colors.lime or colors.gray, function() st.list = "good" end)
    if x + 8 > W then y = y + 1; x = 12 end   -- dar monitor: alt satira
    btn(x, y, " IGNORE ", st.list == "ignore" and colors.lime or colors.gray, function() st.list = "ignore" end)
    y = y + 1
    text(12, y, ({ focus = "aranir, damara kol gider, asla atilmaz",
      good = "tutulur, sadece envanter tamamen dolunca atilir",
      ignore = "listede kalir ama yokmus gibi: aranmaz, atilir" })[st.list] or "", colors.gray, W - 13)
    y = y + 2
    text(2, y, "Simge:", colors.lightGray)
    x = btn(12, y, " '" .. st.sym .. "' ", st.color, function() end)
    btn(x, y, " SEC ", colors.cyan, function()
      local opts = {}
      for _, s in ipairs(Blocks.SYMBOLS) do
        opts[#opts + 1] = { label = " " .. s .. "   " .. (s == " " and "(bos)" or ""), value = s, bg = st.color }
      end
      P.pick("Simge sec", opts, function(v) st.sym = v end)
    end)
    y = y + 2
    text(2, y, "Renk:", colors.lightGray)
    x = btn(12, y, "     ", st.color, function() end)
    text(x, y, Blocks.colorName(st.color), colors.white)
    btn(x + 11, y, " SEC ", colors.cyan, function()
      local opts = {}
      for _, n in ipairs(Blocks.COLOR_NAMES) do opts[#opts + 1] = { label = n, value = colors[n], bg = colors[n] } end
      P.pick("Renk sec", opts, function(v) st.color = v end)
    end)
    y = y + 2
    text(2, y, "Haritada:", colors.lightGray)
    text(12, y, st.sym, fgFor(st.color), nil, st.color)
    text(14, y, "(varsayilan: bos beyaz kare)", colors.gray, W - 15)

    x = 2
    x = btn(x, H, entry and " KAYDET " or " EKLE ", colors.lime, function()
      if st.name == "" then P.flash("Blok adi bos olamaz"); return end
      if st.old and st.old ~= st.name then Blocks.remove(st.old) end
      local ok, err = ctl.blockAdd(st.name, st.list, st.sym, st.color)
      if try(ok, err) then P.pop() end
    end)
    if entry then
      x = btn(x, H, " SIL ", colors.red, function()
        P.confirm(entry.name .. " listeden silinsin mi?", function()
          try(ctl.blockRemove(entry.name)); P.pop()
        end)
      end)
    end
    btn(x, H, " IPTAL ", colors.orange, P.pop)
  end
  P.push(m)
end

function P.blocksPage()
  P.menu("Blok listeleri (dokun: duzenle)", function()
    local items = {}
    for _, list in ipairs({ "focus", "good", "ignore" }) do
      items[#items + 1] = { label = ({ focus = "FOCUS - aranir, asla atilmaz", good = "GOOD TO HAVE - envanter dolunca atilir",
        ignore = "IGNORE - gecici kapali (yokmus gibi)" })[list], fg = colors.yellow }
      for _, e in ipairs(Blocks.entries) do
        if e.list == list then
          items[#items + 1] = { label = "[" .. e.sym .. "] " .. e.name, bg = list == "ignore" and colors.gray or e.color,
            fn = function() blockEditor(e) end }
        end
      end
    end
    items[#items + 1] = { label = "Listede olmayan her esya (yakit haric) aninda atilir.", fg = colors.gray }
    return items
  end, { buttons = { { label = " + YENI BLOK ", bg = colors.lime, fn = function() blockEditor(nil) end } } })
end

function P.oresPage()
  P.menu("Haritadaki kazilmamis bloklar", function()
    local items = {}
    for _, r in ipairs(P.ctl.oreStats()) do
      local e = Blocks.find(r.name)
      items[#items + 1] = { label = ("%-5s %-28s %d"):format(r.list or "", r.name, r.count), fg = colors.white, bg = nil }
      if e then items[#items].fg = (e.color == colors.black) and colors.gray or e.color end
    end
    if #items == 0 then items[1] = { label = "(henuz kayitli focus/good blok yok)", fg = colors.gray } end
    table.insert(items, 1, { label = "Bilinen hucre: " .. Map.known, fg = colors.lightGray })
    return items
  end)
end

---------------------------------------------------------------- 3B goruntuleyici
local function leaderPos()
  local f = P.focus
  local L = f and f:member("leader")
  if L and L.pos then return L.pos, f.heading or L.dir end
  for _, m in pairs(P.ctl.members) do if m.pos then return m.pos, m.dir end end
  return nil
end

function P.view3d()
  local lp, lh = leaderPos()
  local cam = R3.defaultCamera(lp, lh)
  local m = { title = "3D", dirty = true, at = 0 }
  local function cmd(fn) return function() fn(); m.dirty = true end end
  m.draw = function(_, W, H)
    if cam.res == nil or cam.resAuto == nil then cam.res = (W * H > 1800) and 2 or 1; cam.resAuto = true end
    -- kontroller (KAPAT ilk; dar monitorde alt satira kayar)
    local st = math.max(1, floor((cam.dist or 12) / 6))
    local ctrl = { { label = " KAPAT ", bg = colors.red, fn = P.pop } }
    local function add(label, bg, f) ctrl[#ctrl + 1] = { label = label, bg = bg, fn = cmd(f) } end
    if cam.mode == "orbit" then
      add(" << ", colors.lightGray, function() R3.orbit(cam, -math.pi / 8, 0) end)
      add(" >> ", colors.lightGray, function() R3.orbit(cam, math.pi / 8, 0) end)
      add(" UST ", colors.lightGray, function() R3.orbit(cam, 0, -0.2) end)
      add(" ALT ", colors.lightGray, function() R3.orbit(cam, 0, 0.2) end)
      add(" YAKIN ", colors.lime, function() R3.zoom(cam, 0.75) end)
      add(" UZAK ", colors.lime, function() R3.zoom(cam, 1.33) end)
      add(" < ", colors.gray, function() R3.pan(cam, -st, 0) end)
      add(" ^ ", colors.gray, function() R3.pan(cam, 0, st) end)
      add(" v ", colors.gray, function() R3.pan(cam, 0, -st) end)
      add(" > ", colors.gray, function() R3.pan(cam, st, 0) end)
    else
      add(" << ", colors.lightGray, function() R3.turn(cam, -math.pi / 8, 0) end)
      add(" ILERI ", colors.lime, function() R3.move(cam, 2, 0, 0) end)
      add(" GERI ", colors.orange, function() R3.move(cam, -2, 0, 0) end)
      add(" >> ", colors.lightGray, function() R3.turn(cam, math.pi / 8, 0) end)
      add(" SOL ", colors.lightGray, function() R3.move(cam, 0, -2, 0) end)
      add(" SAG ", colors.lightGray, function() R3.move(cam, 0, 2, 0) end)
      add(" YUKARI ", colors.lightGray, function() R3.move(cam, 0, 0, 1) end)
      add(" ASAGI ", colors.lightGray, function() R3.move(cam, 0, 0, -1) end)
      add(" BAK^ ", colors.lightGray, function() R3.turn(cam, 0, 0.2) end)
      add(" BAKv ", colors.lightGray, function() R3.turn(cam, 0, -0.2) end)
    end
    add(" MERKEZ ", colors.cyan, function()
      if not R3.focusMap(cam) then P.flash("Harita henuz bos") end
    end)
    add(" LIDER ", colors.cyan, function()
      local p = leaderPos()
      if p then R3.focusPoint(cam, p, 12) else P.flash("Lider konumu yok") end
    end)
    add(cam.mode == "orbit" and " MOD:ORBIT " or " MOD:YURU ", colors.yellow, function() R3.toggleMode(cam) end)
    add(" XRAY ", cam.xray and colors.lime or colors.gray, function() cam.xray = not cam.xray end)
    add(" DETAY ", cam.res == 1 and colors.lime or colors.gray, function() cam.res = (cam.res == 1) and 2 or 1 end)
    local rows = flow(ctrl, 1, W)

    local vh = math.max(3, H - 1 - #rows)
    if m.dirty or U.now() - m.at > 3 or m.w ~= W or m.h ~= vh then
      m.frame = R3.render(cam, W, vh, R3.occupancy(P.ctl.members, SLOT_CHAR), true)
      m.dirty, m.at, m.w, m.h = false, U.now(), W, vh
    end
    R3.blit(P.mon, m.frame, 2)
    local info
    if cam.mode == "orbit" then
      info = (" 3D ORBIT  hedef %d,%d,%d  uzaklik %d  %s"):format(floor(cam.target.x), floor(cam.target.y), floor(cam.target.z),
        floor(cam.dist), R3.headingName(cam))
    else
      info = (" 3D YURU  %d,%d,%d  %s  bakis:%d"):format(floor(cam.x), floor(cam.y), floor(cam.z), R3.headingName(cam),
        math.floor(math.deg(cam.pitch)))
    end
    info = info .. (cam.xray and "  XRAY" or "") .. (cam.res > 1 and "  (hizli)" or "")
    text(1, 1, pad(info, W), colors.yellow, W, colors.gray)

    drawFlow(rows, H - #rows + 1)
  end
  P.push(m)
end

---------------------------------------------------------------- ortak metinler
local STATE_TR = {
  idle = "BOSTA", ready = "HAZIR", deploying = "YERLESIYOR", mining = "KAZIYOR", paused = "DURAKLADI",
  recalling = "DONUYOR", parked = "PARK", error = "HATA",
}
local AGENT_TR = {
  ["goto"] = "yuruyor", vein = "damar kaziyor", follow = "konvoyda", park = "park ediyor", service = "hizmet aliyor",
  feed = "yakit veriyor", approach = "yaklasiyor", idle = "bekliyor", stop = "durdu", calibrate = "GPS ayari",
  ["yol veriyor"] = "yol veriyor", boot = "aciliyor",
}
local SLOT_TR = { leader = "lider" }
local SEV_COLOR = { crit = colors.red, warn = colors.orange, info = colors.lightBlue }
local SEV_TR = { crit = "KRITIK", warn = "UYARI", info = "bilgi" }
local DIR_TR = { [0] = "KUZEY", [1] = "DOGU", [2] = "GUNEY", [3] = "BATI" }
local function dirTr(d) return d and DIR_TR[d % 4] or "?" end

local function stateText(e)
  if e.state == "parked" then return e.outpost and "KARAKOLDA" or "PARK ETTI" end
  return STATE_TR[e.state] or tostring(e.state):upper()
end

local function fuelFrac(m)
  local cap = (m.kind == "loader") and (cfg.outpostLoaderFuel or 5000) or (cfg.outpostMinerFuel or 5000)
  return (m.fuel or 0) / cap
end

local function fuelColor(f)
  if f > 0.4 then return colors.lime elseif f > 0.15 then return colors.yellow end
  return colors.red
end

-- Birimin rota ilerlemesi (0..1); karakola donerken kaldigi yer
local function unitProg(u)
  local s = u.s or 0
  if u.state == "parked" or u.state == "recalling" then s = math.max(s, u.resumeS or 0) end
  return math.min(1, s / math.max(1, (u.laneLen or u.cfg.length) or 1))
end

-- Ekibin ozet bilgileri: cevrimici, toplam, en dusuk yakit, rota ilerlemesi (0..1)
local function teamInfo(ctl, e)
  local isSwarm = getmetatable(e) == ctl.Swarm
  local units = isSwarm and e:groupList() or { e }
  local on, tot, minFuel, prog = 0, 0, nil, nil
  for _, u in ipairs(units) do
    local a, b = u:onlineCount()
    on, tot = on + a, tot + b
    for _, s in ipairs(u:slotList()) do
      local m = u:member(s)
      if m and U.online(m) and type(m.fuel) == "number" then minFuel = math.min(minFuel or m.fuel, m.fuel) end
    end
    local p = unitProg(u)
    prog = math.min(prog or p, p)
  end
  return on, tot, minFuel, prog or 0
end

-- Ekibe (ya da ekip uyesine) ait uyarilarin en kotusu
local function entAlert(name)
  local top
  for _, a in ipairs(Watch.visible(name, 2)) do
    if not top or Watch.SEV[a.sev] > Watch.SEV[top] then top = a.sev end
  end
  return top
end

---------------------------------------------------------------- harita
local function cellStyle(name)
  if not name then return " ", colors.black, colors.black end
  if U.PASSABLE[name] then
    if name == "water" then return "~", colors.lightBlue, colors.blue end
    if name == "lava" then return "~", colors.yellow, colors.orange end
    return " ", colors.gray, colors.gray
  end
  local e = Blocks.find(name)
  if e then return e.sym, fgFor(e.color), e.color end
  if name:find("bedrock") then return "#", colors.gray, colors.black end
  return " ", colors.lightGray, colors.lightGray
end

-- Haritanin merkezi: sabitlenmis nokta (uyaridan "haritada goster") ya da secili ekibin lideri
local function mapCenter(ctl)
  if P.pin then return P.pin end
  local f = P.focus
  if f then
    local L = f:member("leader")
    if L and L.pos then return L.pos end
    if f.origin then return f.origin end
  end
  for _, m in pairs(ctl.members) do if m.pos then return m.pos end end
  return { x = 0, y = 64, z = 0 }
end

-- Kus bakisi harita + alt satirda harita dugmeleri
local function drawMap(ctl, X0, Y0, w, h)
  local mon = P.mon
  local center = mapCenter(ctl)
  if P.follow or not P.y then P.y = center.y end
  local cx, cz = center.x + P.panX, center.z + P.panZ
  local mh = h - 1
  local occ = {}
  for _, m in pairs(ctl.members) do
    if m.pos and m.pos.y == P.y then
      local u = m.unit and ctl.units[m.unit]
      local fg = U.online(m) and colors.white or colors.red
      if u and u.busy[m.slot or ""] then fg = colors.yellow end
      occ[m.pos.x .. "," .. m.pos.z] = { c = m.slot and SLOT_CHAR[m.slot] or "?", fg = fg }
    end
  end
  for _, o in pairs(ctl.outposts) do
    if o.pos.y == P.y then
      local k = o.pos.x .. "," .. o.pos.z
      if not occ[k] then occ[k] = { c = "K", fg = colors.orange } end
    end
    for _, p in ipairs(o.points or {}) do
      if p.pos.y == P.y then
        local k = p.pos.x .. "," .. p.pos.z
        if not occ[k] then occ[k] = { c = p.type == "fuel" and "Y" or "B", fg = colors.orange } end
      end
    end
  end
  if P.pin and P.pin.y == P.y then
    local k = P.pin.x .. "," .. P.pin.z
    occ[k] = occ[k] or { c = "X", fg = colors.red }
  end
  local x0, z0 = cx - math.floor(w / 2), cz - math.floor(mh / 2)
  for row = 1, mh do
    local z = z0 + row - 1
    local t, f, b = {}, {}, {}
    for col = 1, w do
      local xx = x0 + col - 1
      local ch, fg, bg = cellStyle(Map.get(xx, P.y, z))
      local o = occ[xx .. "," .. z]
      if o then ch, fg = o.c, o.fg; if bg == colors.gray then bg = colors.black end end
      t[col], f[col], b[col] = ch, hex(fg), hex(bg)
    end
    mon.setCursorPos(X0, Y0 + row - 1)
    mon.blit(table.concat(t), table.concat(f), table.concat(b))
  end
  -- harita dugmeleri (son satir)
  local y = Y0 + h - 1
  mon.setCursorPos(X0, y)
  mon.setBackgroundColor(colors.gray)
  mon.write(string.rep(" ", w))
  local items = {
    { label = "Y-", bg = colors.lightGray, fn = function() P.follow = false; P.y = P.y - 1 end },
    { label = "y=" .. P.y, text = true },
    { label = "Y+", bg = colors.lightGray, fn = function() P.follow = false; P.y = P.y + 1 end },
    { label = P.follow and "TAKIP" or "takip", bg = P.follow and colors.lime or colors.lightGray,
      fn = function() P.follow = not P.follow end },
    { label = "<", bg = colors.lightGray, fn = function() P.panX = P.panX - math.floor(w / 3) end },
    { label = "^", bg = colors.lightGray, fn = function() P.panZ = P.panZ - math.floor(mh / 3) end },
    { label = "v", bg = colors.lightGray, fn = function() P.panZ = P.panZ + math.floor(mh / 3) end },
    { label = ">", bg = colors.lightGray, fn = function() P.panX = P.panX + math.floor(w / 3) end },
    { label = "ORTALA", bg = colors.lightGray, fn = function() P.panX, P.panZ, P.pin = 0, 0, nil; P.follow = true end },
  }
  local x = X0
  for _, it in ipairs(items) do
    if x + #it.label - 1 > X0 + w - 1 then break end
    if it.text then text(x, y, it.label, colors.white, nil, colors.gray)
    else btn(x, y, it.label, it.bg, it.fn) end
    x = x + #it.label + 1
  end
end

-- Haritada bir noktayi goster
local function showOnMap(pos)
  P.pin = U.copyPos(pos)
  P.panX, P.panZ, P.follow, P.y = 0, 0, false, pos.y
  P.clearModals()
  if P.compact then P.mapPage() end
end

function P.mapPage()
  local m = { title = "Harita" }
  m.draw = function(_, W, H)
    drawMap(P.ctl, 1, 2, W, H - 2)
    btn(1, H, " KAPAT ", colors.red, P.pop)
  end
  P.push(m)
end

---------------------------------------------------------------- sefer raporu / skor tablosu
local RANK_COLOR = { colors.yellow, colors.lightGray, colors.orange }

local function rowName(r)
  local s = (r.group and (r.group .. "/") or "") .. (SLOT_TR[r.slot] or tostring(r.slot or r.kind or "?"))
  return "#" .. r.id .. " " .. s
end

-- Satir tablosu: rows (puana gore sirali), y0'dan H'ye kadar; donus: son y
local function drawScoreTable(rows, x, y0, W, ymax, page, per)
  local cols = { { k = "mined", h = "BLOK", w = 7 }, { k = "ores", h = "CEVHER", w = 7 } }
  if W >= 48 then cols[#cols + 1] = { k = "fed", h = "YAKIT", w = 6 } end
  if W >= 58 then cols[#cols + 1] = { k = "dist", h = "YOL", w = 7 } end
  if W >= 66 then cols[#cols + 1] = { k = "veins", h = "DAMAR", w = 6 } end
  local fixed = 5
  for _, c in ipairs(cols) do fixed = fixed + c.w end
  fixed = fixed + 7 + 1
  local nameW = math.max(9, math.min(18, W - fixed - 12))
  local barW = W - fixed - nameW
  local head = (" %-3s %-" .. nameW .. "s"):format("#", "TURTLE")
  for _, c in ipairs(cols) do head = head .. ("%" .. c.w .. "s"):format(c.h) end
  head = head .. ("%7s"):format("PUAN")
  text(x, y0, pad(head, W), colors.black, W, colors.lightGray)
  local maxP = 1
  for _, r in ipairs(rows) do maxP = math.max(maxP, r.points or 0) end
  local y = y0 + 1
  local first = (page - 1) * per + 1
  for i = first, math.min(#rows, first + per - 1) do
    if y > ymax then break end
    local r = rows[i]
    local fg = RANK_COLOR[i] or colors.white
    local line = (" %-3s %-" .. nameW .. "s"):format(i .. ".", rowName(r):sub(1, nameW))
    for _, c in ipairs(cols) do line = line .. ("%" .. c.w .. "s"):format(U.num(r[c.k] or 0)) end
    line = line .. ("%7s"):format(U.num(r.points or 0))
    text(x, y, line, fg, W)
    if barW >= 4 then meter(x + #line + 1, y, barW, (r.points or 0) / maxP, r.kind == "loader" and colors.cyan or colors.lime) end
    y = y + 1
  end
  return y
end

-- Sefer raporlari: idx = gosterilecek rapor (yeniden eskiye gezilir); mode "trip" | "all"
-- popup: ekip donunce kendiliginden acildi -> hep en yeni raporu gosterir ve dokunulmazsa
-- bir sure sonra kapanir (duvardaki monitor raporda takili kalmasin)
P.REPORT_AUTOCLOSE = 120
function P.reportViewer(idx, filter, popup)
  local m = { title = "SKOR TABLOSU", mode = "trip", page = 1 }
  if popup then m.follow, m.closeAt = true, U.now() + P.REPORT_AUTOCLOSE end
  m.onTouch = function() m.follow, m.closeAt = nil, nil end
  local function list()
    local r = {}
    for _, rep in ipairs(Score.reports) do if not filter or rep.name == filter then r[#r + 1] = rep end end
    return r
  end
  local reps = list()
  m.i = idx or #reps
  m.draw = function(_, W, H)
    reps = list()
    if m.closeAt and U.now() > m.closeAt then P.pop(); return end
    if m.follow then m.i = #reps; Score.unseen = 0 end
    local nav = { { label = " KAPAT ", bg = colors.red, fn = P.pop } }
    -- alt dugmeler icin en kotu durumda gereken satir sayisi (icerik bunun ustunde kalir)
    local worst = flow({ { label = " KAPAT " }, { label = " ^ " }, { label = " v " }, { label = " < ESKI " }, { label = "99/99" },
      { label = " YENI > " }, { label = " TUM ZAMANLAR " }, { label = "(120 sn sonra kapanir)" } }, 2, W - 1)
    local bottom = H - #worst   -- icerigin kullanabilecegi son satir
    local y = 3
    if m.mode == "all" then
      m.title = "SKOR TABLOSU - TUM ZAMANLAR"
      text(2, y, "Her turtle'in bu kontrolcudeki toplam isi.", colors.lightGray, W - 2); y = y + 1
      local P_ = Score.PTS
      text(2, y, ("Puan: blok %d, cevher %d, damar %d, aktarilan komur %d, 5 blok yol 1, loader dakikasi %d"):format(
        P_.mined, P_.ores, P_.veins, P_.fed, P_.guard), colors.gray, W - 2); y = y + 2
      local rows = Score.allTime(P.ctl)
      local per = math.max(1, bottom - y)
      local pages = math.max(1, math.ceil(#rows / per))
      m.page = math.min(m.page, pages)
      if #rows == 0 then text(2, y, "(henuz kayit yok)", colors.gray)
      else drawScoreTable(rows, 1, y, W, bottom, m.page, per) end
      nav[#nav + 1] = { label = " SEFER RAPORLARI ", bg = colors.cyan, fn = function() m.mode = "trip"; m.page = 1 end }
      if pages > 1 then
        nav[#nav + 1] = { label = " < ", bg = colors.lightGray, fn = function() m.page = math.max(1, m.page - 1) end }
        nav[#nav + 1] = { label = m.page .. "/" .. pages, text = true }
        nav[#nav + 1] = { label = " > ", bg = colors.lightGray, fn = function() m.page = math.min(pages, m.page + 1) end }
      end
    else
      local r = reps[m.i] or reps[#reps]
      if not r then
        m.title = "SKOR TABLOSU"
        for _, l in ipairs(wrap("Henuz sefer raporu yok. Bir ekip karakola donunce (DURDUR, yakit/envanter dolmasi ya da rota bitince) burada hangi turtle'in ne kadar is yaptigi gosterilir.", W - 3)) do
          text(2, y, l, colors.lightGray); y = y + 1
        end
      else
        m.i = math.max(1, math.min(m.i, #reps))
        m.title = ("SEFER RAPORU - %s  (%s)"):format(r.name, r.date or "")
        text(2, y, "Donus sebebi: ", colors.lightGray)
        text(16, y, r.why or "-", colors.white, W - 16); y = y + 1
        text(2, y, ("Sure: %s"):format(U.dur(r.dur)), colors.white)
        if W >= 44 then
          text(22, y, ("TOPLAM PUAN: %s"):format(U.num(r.tot.points)), colors.yellow, W - 22); y = y + 1
        else
          y = y + 1
          text(2, y, ("TOPLAM PUAN: %s"):format(U.num(r.tot.points)), colors.yellow, W - 2); y = y + 1
        end
        local tl = ("Kirilan %s blok, %s cevher, %s damar, %s komur aktarildi, %s blok yol"):format(U.num(r.tot.mined),
          U.num(r.tot.ores), U.num(r.tot.veins), U.num(r.tot.fed), U.num(r.tot.dist))
        for _, l in ipairs(wrap(tl, W - 3)) do text(2, y, l, colors.lightGray); y = y + 1 end
        if (r.tot.dep or 0) > 0 then text(2, y, "Karakola teslim: " .. U.num(r.tot.dep) .. " esya", colors.lightGray); y = y + 1 end
        y = y + 1
        local titles = Score.titles(r)
        local tl = {}
        if #titles > 0 then
          local parts = {}
          for _, t in ipairs(titles) do parts[#parts + 1] = t.title .. ": " .. rowName(t.row) end
          tl = wrap("* " .. table.concat(parts, "  * "), W - 3)
          while #tl > 2 do tl[#tl] = nil end
        end
        local tableEnd = bottom - #tl
        local per = math.max(1, tableEnd - y)
        local pages = math.max(1, math.ceil(#r.rows / per))
        m.page = math.min(m.page, pages)
        y = drawScoreTable(r.rows, 1, y, W, tableEnd, m.page, per)
        for i, l in ipairs(tl) do text(2, bottom - #tl + i, l, colors.yellow, W - 2) end
        if y < tableEnd - 1 then
          local P_ = Score.PTS
          text(2, y + 1, ("Puan: blok %d, cevher %d, damar %d, aktarilan komur %d, 5 blok yol 1, loader dakikasi %d (sadece eglence icin)")
            :format(P_.mined, P_.ores, P_.veins, P_.fed, P_.guard), colors.gray, W - 2)
        end
        if pages > 1 then
          nav[#nav + 1] = { label = " ^ ", bg = colors.lightGray, fn = function() m.page = math.max(1, m.page - 1) end }
          nav[#nav + 1] = { label = " v ", bg = colors.lightGray, fn = function() m.page = math.min(pages, m.page + 1) end }
        end
      end
      if #reps > 1 then
        nav[#nav + 1] = { label = " < ESKI ", bg = colors.lightGray, fn = function() m.i = math.max(1, m.i - 1); m.page = 1 end }
        nav[#nav + 1] = { label = m.i .. "/" .. #reps, text = true }
        nav[#nav + 1] = { label = " YENI > ", bg = colors.lightGray, fn = function() m.i = math.min(#reps, m.i + 1); m.page = 1 end }
      end
      nav[#nav + 1] = { label = " TUM ZAMANLAR ", bg = colors.cyan, fn = function() m.mode = "all"; m.page = 1 end }
    end
    if m.closeAt then
      nav[#nav + 1] = { label = ("(%d sn sonra kapanir)"):format(math.max(0, math.ceil(m.closeAt - U.now()))), text = true, fg = colors.gray }
    end
    local rows = flow(nav, 2, W - 1)
    drawFlow(rows, H - #rows + 1)
  end
  P.push(m)
  return m
end

---------------------------------------------------------------- uyarilar
local function alertDetail(a)
  local ctl = P.ctl
  P.menu(SEV_TR[a.sev] .. " - ayrinti", function()
    local W = select(1, P.mon.getSize())
    local items = {}
    for _, l in ipairs(wrap(a.text, W - 3)) do items[#items + 1] = { label = l, fg = SEV_COLOR[a.sev] } end
    items[#items + 1] = { label = "Suredir: " .. U.dur(U.now() - (a.since or U.now())), fg = colors.lightGray }
    if a.hint then
      items[#items + 1] = { label = "" }
      for _, l in ipairs(wrap("Ne yapmali: " .. a.hint, W - 3)) do items[#items + 1] = { label = l, fg = colors.white } end
    end
    items[#items + 1] = { label = "" }
    if a.pos then
      items[#items + 1] = { label = "HARITADA GOSTER  (" .. U.key(a.pos) .. ")", bg = colors.cyan, fn = function() showOnMap(a.pos) end }
    end
    if a.ent and ctl.entity(a.ent) then
      items[#items + 1] = { label = "EKIBE GIT: " .. a.ent, bg = colors.lightBlue, fn = function()
        P.selName, P.sub = a.ent, nil
        P.clearModals()
      end }
    end
    items[#items + 1] = { label = "GIZLE (gordum)", bg = colors.lightGray, fn = function() Watch.ack(a.key); P.pop() end }
    return items
  end)
end

function P.alertsPage()
  P.menu("UYARILAR", function()
    local items = {}
    local vis = Watch.visible(nil, 1)
    local hidden = 0
    for _, a in ipairs(Watch.list) do if Watch.acked[a.key] then hidden = hidden + 1 end end
    if #vis == 0 then
      items[1] = { label = "Uyari yok, her sey yolunda.", fg = colors.lime }
    end
    for _, a in ipairs(vis) do
      items[#items + 1] = { label = ("%-6s %s"):format(SEV_TR[a.sev], a.text), bg = SEV_COLOR[a.sev], fn = function() alertDetail(a) end }
    end
    if hidden > 0 then items[#items + 1] = { label = "(" .. hidden .. " gizlenmis uyari; sorun cozulunce kendiliginden silinir)", fg = colors.gray } end
    return items
  end, { buttons = { { label = " TUMUNU GIZLE ", bg = colors.lightGray, fn = function()
    for _, a in ipairs(Watch.list) do Watch.ack(a.key) end
  end } } })
end

---------------------------------------------------------------- turtle listesi
local function turtleDetail(m)
  local ctl = P.ctl
  P.menu("Turtle #" .. m.id, function()
    local on = U.online(m)
    local a = m.acc or {}
    local items = {
      { label = ("Tur: %s   Ekip: %s"):format(tostring(m.kind), m.unit and (m.unit .. " / " .. (SLOT_TR[m.slot] or m.slot)) or "(bosta)"),
        fg = colors.white },
      { label = on and ("Cevrimici - " .. (AGENT_TR[m.state] or tostring(m.state)))
        or ("CEVRIMDISI - son sinyal " .. (m.lastSeen and (U.dur(U.now() - m.lastSeen) .. " once") or "hic")),
        fg = on and colors.lime or colors.red },
      { label = "Konum: " .. (m.pos and U.key(m.pos) or "?") .. "  Yakit: " .. U.num(m.fuel or 0) .. "  Komur: " .. tostring(m.fuelItems or 0),
        fg = colors.lightGray },
      { label = ("Toplam: %s blok, %s cevher, %s komur aktardi, %s blok yol"):format(U.num(a.mined or 0), U.num(a.ores or 0),
        U.num(a.fed or 0), U.num(a.dist or 0)), fg = colors.lightGray },
      { label = "" },
    }
    if m.pos then items[#items + 1] = { label = "HARITADA GOSTER", bg = colors.cyan, fn = function() showOnMap(m.pos) end } end
    if m.unit and not ctl.autoOn(ctl.units[m.unit]) then
      items[#items + 1] = { label = "EKIPTEN CIKAR", bg = colors.orange, fn = function() ctl.unassign(m); P.pop() end }
    end
    return items
  end)
end

function P.turtlesPage()
  local ctl = P.ctl
  P.menu("TURTLE'LAR (dokun: ayrinti)", function()
    local ids = {}
    for id in pairs(ctl.members) do ids[#ids + 1] = id end
    table.sort(ids)
    local items = {}
    for _, id in ipairs(ids) do
      local m = ctl.members[id]
      local on = U.online(m)
      local where = m.unit and (m.unit .. "/" .. (SLOT_TR[m.slot] or m.slot or "?")) or "bosta"
      items[#items + 1] = {
        label = ("#%-4d %-6s %-16s F%-6s %-14s %s"):format(id, tostring(m.kind), where:sub(1, 16), U.num(m.fuel or 0),
          on and (AGENT_TR[m.state] or tostring(m.state)) or "CEVRIMDISI", m.pos and U.key(m.pos) or ""),
        bg = on and (m.unit and colors.lightGray or colors.white) or colors.red,
        fn = function() turtleDetail(m) end,
      }
    end
    if #items == 0 then items[1] = { label = "(henuz turtle yok: turtle'lara 'install.lua miner/loader' kurun)", fg = colors.gray } end
    return items
  end)
end

---------------------------------------------------------------- menu
function P.mainMenu()
  local n = Watch.summary()
  P.menu("MENU", {
    { label = "SKOR TABLOSU      sefer raporlari, tum zamanlar", bg = colors.yellow, fn = function() P.pop(); P.reportViewer() end },
    { label = "UYARILAR (" .. n .. ")       kayip / takili turtle'lar", bg = n > 0 and colors.orange or colors.lightGray,
      fn = function() P.pop(); P.alertsPage() end },
    { label = "TURTLE'LAR        tum turtle'lar ve konumlari", bg = colors.lightGray, fn = function() P.pop(); P.turtlesPage() end },
    { label = "HARITA            tam ekran kus bakisi", bg = colors.lightGray, fn = function() P.pop(); P.mapPage() end },
    { label = "3D GORUNUM        haritanin 3B gorunumu", bg = colors.lightGray, fn = function() P.pop(); P.view3d() end },
    { label = "KARAKOLLAR        yakit / bosaltma noktalari", bg = colors.orange, fn = function() P.pop(); P.outpostsPage() end },
    { label = "BLOK LISTELERI    ne aranir, ne tutulur", bg = colors.lightBlue, fn = function() P.pop(); P.blocksPage() end },
    { label = "CEVHERLER         haritada kalan cevherler", bg = colors.lightBlue, fn = function() P.pop(); P.oresPage() end },
    { label = "YENI EKIP         solo / grup / suru olustur", bg = colors.lime, fn = function() P.pop(); P.newMenu() end },
  })
end

---------------------------------------------------------------- baslat / durdur
local function pickOutpostThen(e, after)
  local ctl = P.ctl
  local opts = {}
  local names = {}
  for n in pairs(ctl.outposts) do names[#names + 1] = n end
  table.sort(names)
  for _, n in ipairs(names) do opts[#opts + 1] = { label = n .. "  " .. U.key(ctl.outposts[n].pos), value = n, bg = colors.orange } end
  if #opts == 0 then
    P.flash("Once bir karakol kurun (MENU > KARAKOLLAR ya da karakola station.lua)")
    P.outpostsPage()
    return
  end
  P.pick(e.name .. " hangi karakoldan calissin?", opts, function(v)
    if try(ctl.attach(e, v)) then after() end
  end)
end

function P.startFlow(e)
  local ctl = P.ctl
  local ok, err, what = ctl.autoReady(e)
  if not ok then
    if what == "team" then
      P.confirm("Ekip eksik", function()
        ctl.fill(e)
        local ok2, err2 = e:validate()
        if ok2 then P.startFlow(e) else P.flash("Hala eksik: " .. tostring(err2)); assignForEntity(e) end
      end, err .. ". Bostaki cevrimici turtle'larla otomatik doldurulsun mu? (HAYIR: elle atamak icin EKIP)")
    elseif what == "outpost" then
      pickOutpostThen(e, function() P.startFlow(e) end)
    else
      P.flash(err)
    end
    return
  end
  local A = e.auto
  local o = ctl.outposts[e.outpost]
  local step = ctl.autoGeometry(e)
  local det
  local I = ctl.autoInfo(e)
  if A and A.band and I and I.lanes then
    det = ("Kaldigi yerden devam eder (y=%d, serit %d/%d). Kat bitince karakola donmeden alt kata iner; sadece envanter/yakit icin donup ayni yerden devam eder.")
      :format(I.y, I.lane or 1, I.lanes)
  elseif A and A.band then
    det = ("Kaldigi yerden devam eder (y=%d)."):format(A.band.top)
  else
    local a, b = ctl.laneSpan(e)
    local R = e.cfg.length or 256
    det = ("Karakol %s'in altindan baslar (ilk kat y=%d). Karakolu ortalayan %dx%d karede (her yone %d blok) %d blok arayla yilan gibi seritler kazar (kanat genisligi). Kat bitince karakola donmeden %d blok inip devam eder; sadece envanter/yakit icin karakola donup kaldigi yerden surdurur.")
      :format(o.name, o.autoNext or (o.pos.y - 5), 2 * R + 1, 2 * R + 1, R, b - a + 1, step)
  end
  P.confirm(e.name .. " kaziya baslasin mi?", function() try(ctl.autoStart(e)) end, det)
end

function P.stopFlow(e)
  local ctl = P.ctl
  P.confirm(e.name .. " durdurulsun mu?", function()
    local ok, msg = ctl.stopTeam(e)
    if not ok then P.flash(msg) elseif msg then P.flash(msg) end
  end, "Ekip isini birakip " .. (e.outpost and "karakola" or "rota basina") ..
    " doner ve park eder. Donunce sefer raporu (skor tablosu) gosterilir. Tekrar BASLAT'a basinca kaldigi yerden devam eder.")
end

---------------------------------------------------------------- elle kontrol
function P.manualMenu(e)
  local ctl = P.ctl
  local function act(a, msg)
    return function()
      if try(ctl.action(e, a)) then P.flash(msg); P.pop() end
    end
  end
  P.menu("Elle kontrol: " .. e.name, function()
    local items = {}
    if ctl.autoOn(e) then
      items[#items + 1] = { label = "Otomatik kazi acik; elle kontrol icin once kapatin.", fg = colors.yellow }
      items[#items + 1] = { label = "OTOMATIGI KAPAT  (ekip su anki isine devam eder)", bg = colors.orange, fn = function()
        ctl.autoStop(e, "elle kontrole gecildi")
      end }
      return items
    end
    items[#items + 1] = { label = "Tek bir rotayi kendiniz yonetin (otomatik kazi kapali).", fg = colors.lightGray }
    items[#items + 1] = { label = "YERLES        rota basina git, dizil", bg = colors.yellow, fn = act("deploy", "Yerlesiyor") }
    items[#items + 1] = { label = "TEK ROTA KAZ  rotayi bir kez kaz, sonra don", bg = colors.lime, fn = act("start", "Kazi basladi") }
    items[#items + 1] = { label = "DURAKLAT      oldugu yerde beklesin", bg = colors.orange, fn = act("pause", "Duraklatildi") }
    items[#items + 1] = { label = "GERI CAGIR    karakola / rota basina don", bg = colors.magenta, fn = act("recall", "Geri cagriliyor") }
    items[#items + 1] = { label = "ACIL DUR      tum turtle'lar hemen dursun", bg = colors.red, fn = act("stop", "Acil durdurma") }
    items[#items + 1] = { label = "" }
    items[#items + 1] = { label = "Rota baslangici: " .. (e.origin and U.key(e.origin) or "(liderin konumu)"), bg = colors.lightGray,
      fn = function() originMenu(e) end }
    items[#items + 1] = { label = "Rota yonu: " .. dirTr(e.heading) .. "   uzunluk: " .. tostring(e.cfg.length), bg = colors.lightGray,
      fn = function() P.pick("Rota yonu", DIR_OPTS, function(d) try(ctl.setHeading(e, d)) end) end }
    items[#items + 1] = { label = "ROTAYI SIFIRLA (bastan basla)", bg = colors.orange, fn = function()
      P.confirm(e.name .. " rotasi sifirlansin mi?", function() try(ctl.resetRoute(e)) end,
        "Ilerleme ve baslangic silinir; sonraki YERLES liderin o anki konumundan baslar.")
    end }
    return items
  end)
end

---------------------------------------------------------------- ekip karti
local function tabs(ctl)
  local r, sn, un = {}, {}, {}
  for n in pairs(ctl.swarms) do sn[#sn + 1] = n end
  for n, u in pairs(ctl.units) do if not u.parent then un[#un + 1] = n end end
  table.sort(sn); table.sort(un)
  for _, n in ipairs(sn) do r[#r + 1] = { name = n, e = ctl.swarms[n] } end
  for _, n in ipairs(un) do r[#r + 1] = { name = n, e = ctl.units[n] } end
  return r
end

-- Bir turtle satiri: "@ lider #4   [====] damar kaziyor"
local function memberLine(u, slot, x, y, SW)
  local m = u:member(slot)
  local ch = SLOT_CHAR[slot] or "?"
  local name = SLOT_TR[slot] or slot
  if not m then
    text(x, y, ("%s %-6s -- bos"):format(ch, name), colors.gray, SW)
    return
  end
  local st, col
  if not U.online(m) then
    st = m.lastSeen and ("KAYIP " .. U.dur(U.now() - m.lastSeen)) or "hic baglanmadi"
    col = colors.red
  elseif m.full then
    st, col = "envanter dolu", colors.orange
  else
    st = AGENT_TR[m.state] or tostring(m.state)
    col = u.busy[slot] and colors.yellow or colors.white
  end
  local head = ("%s %-6s #%-4d"):format(ch, name, m.id)
  text(x, y, head, col)
  local f = fuelFrac(m)
  meter(x + #head, y, 4, f, fuelColor(f))
  text(x + #head + 5, y, st, col, SW - #head - 5)
end

-- Durum rozeti + mesaj + ilerleme + sefer
local function drawStatus(ctl, e, sx, y, SW)
  local isSwarm = getmetatable(e) == ctl.Swarm
  local auto = ctl.autoOn(e)
  local st = " " .. stateText(e) .. " "
  btn(sx, y, st, STATE_COLOR[e.state] or colors.lightGray)
  if auto then text(sx + #st + 1, y, "OTOMATIK KAZI", colors.lime, SW - #st - 1)
  elseif not (e.parent) then text(sx + #st + 1, y, "otomatik kapali", colors.gray, SW - #st - 1) end
  y = y + 1
  local msg = e.msg or ""
  if e.state == "recalling" and e.returnWhy then msg = "Donus sebebi: " .. e.returnWhy end
  local lines = wrap(msg, SW)
  for i = 1, math.min(2, #lines) do text(sx, y, lines[i], colors.lightGray, SW); y = y + 1 end
  local I = ctl.autoInfo(e)
  if I and I.y and not e.parent then
    text(sx, y, ("Kat y=%d  %s %sserit %s/%s  %d rota"):format(I.y, dirTr(I.heading),
      I.leg == 1 and "ust " or (I.leg == 2 and "alt " or ""), tostring(I.lane or "-"), tostring(I.lanes or "-"), I.routes),
      auto and colors.white or colors.gray, SW)
    y = y + 1
  end
  local on, tot, minFuel, prog = teamInfo(ctl, e)
  text(sx, y, "Rota", colors.lightGray)
  local bw = SW - 10
  meter(sx + 5, y, bw, prog, colors.lime)
  text(sx + 6 + bw, y, ("%3d%%"):format(math.floor(prog * 100 + 0.5)), colors.white)
  y = y + 1
  local el = ("Ekip %d/%d cevrimici"):format(on, tot)
  text(sx, y, el, on < tot and colors.red or colors.lightGray)
  if minFuel and #el + 16 <= SW then
    text(sx + #el + 2, y, "min yakit " .. U.num(minFuel), minFuel < 500 and colors.red or colors.lightGray, SW - #el - 2)
  end
  y = y + 1
  local T = e.trip
  if T and T.start and not e.parent then
    local mined = 0
    for id, sn in pairs(T.snap or {}) do
      local m = ctl.members[id]
      if m and m.acc then mined = mined + math.max(0, (m.acc.mined or 0) - ((sn.a or {}).mined or 0)) end
    end
    text(sx, y, ("Sefer %s  %s blok kirildi"):format(U.dur(U.now() - T.start), U.num(mined)), colors.lightGray, SW)
    y = y + 1
  end
  return y
end

-- Ekibe ait uyarilar (en fazla n satir)
local function drawEntAlerts(name, sx, y, SW, n)
  local list = Watch.visible(name, 2)
  if #list == 0 then return y end
  for i = 1, math.min(n, #list) do
    local a = list[i]
    btn(sx, y, pad("! " .. a.text, SW), SEV_COLOR[a.sev], function() alertDetail(a) end)
    y = y + 1
  end
  if #list > n then
    btn(sx, y, pad(("  +%d uyari daha"):format(#list - n), SW), colors.gray, P.alertsPage)
    y = y + 1
  end
  return y
end

local function drawTeam(ctl, e, sx, y, SW, H)
  local isSwarm = getmetatable(e) == ctl.Swarm
  local kind = isSwarm and ("SURU, " .. #e:groupList() .. " grup") or (e.kind == "solo" and "SOLO" or "GRUP")
  text(sx, y, e.name, colors.yellow, SW)
  text(sx + #e.name + 1, y, "(" .. kind .. ")" .. (e.outpost and ("  K:" .. e.outpost) or ""), colors.gray, SW - #e.name - 1)
  y = y + 1
  y = drawStatus(ctl, e, sx, y, SW)
  y = y + 1
  -- tek buyuk dugme (yer varsa 3 satir yuksekliginde)
  local st = e.state
  local label, bg, fn
  if ctl.autoOn(e) or st == "mining" or st == "deploying" then
    label, bg, fn = "DURDUR", colors.red, function() P.stopFlow(e) end
  elseif st == "recalling" then
    label, bg, fn = "KARAKOLA DONUYOR...", colors.magenta, function() P.startFlow(e) end
  else
    label, bg, fn = "BASLAT", colors.lime, function() P.startFlow(e) end
  end
  if H >= 34 then
    bigBtn(sx, y, SW, "", bg, fn); bigBtn(sx, y + 1, SW, label, bg, fn); bigBtn(sx, y + 2, SW, "", bg, fn)
    y = y + 4
  else
    bigBtn(sx, y, SW, label, bg, fn)
    y = y + 2
  end
  local rows = flow({
    { label = " EKIP ", bg = colors.lightBlue, fn = function() assignForEntity(e) end },
    { label = " AYAR ", bg = colors.lightBlue, fn = function() P.settings(e) end },
    { label = " ELLE ", bg = colors.lightGray, fn = function() P.manualMenu(e) end },
    { label = " SKOR ", bg = colors.yellow, fn = function() P.reportViewer(nil, e.name) end },
  }, sx, sx + SW - 1)
  y = drawFlow(rows, y) + 1
  y = drawEntAlerts(e.name, sx, y, SW, 3)
  if y < H then y = y + 1 end

  if isSwarm then
    text(sx, y, "KATMANLAR (dokun: ayrinti)", colors.white, SW); y = y + 1
    local gs = e:groupList()
    for i = #gs, 1, -1 do
      if y > H then break end
      local g = gs[i]
      local on, tot = g:onlineCount()
      local label = ("%d %-9s%4d%% %-10s %d/%d"):format(i, g.name:sub(1, 9),
        math.floor(unitProg(g) * 100 + 0.5), stateText(g), on, tot)
      btn(sx, y, pad(label, SW), (on < tot and colors.red) or STATE_COLOR[g.state] or colors.lightGray, function() P.sub = g.name end)
      y = y + 1
    end
  else
    text(sx, y, "TURTLE'LAR       yakit  is", colors.white, SW); y = y + 1
    for _, slot in ipairs(e:slotList()) do
      if y > H then break end
      if e.slots[slot] or e.kind == "solo" or slot == "leader" or slot == "M" then
        memberLine(e, slot, sx, y, SW)
        y = y + 1
      end
    end
  end
  return y + 1
end

-- Suru icindeki grubun ayrintisi
local function drawGroup(ctl, g, sx, y, SW, H)
  btn(sx, y, "< " .. g.parent, colors.lightGray, function() P.sub = nil end)
  y = y + 1
  text(sx, y, g.name, colors.yellow, SW)
  text(sx + #g.name + 1, y, "(grup, " .. g.parent .. " surusunde)", colors.gray, SW - #g.name - 1)
  y = y + 1
  y = drawStatus(ctl, g, sx, y, SW) + 1
  local rows = flow({
    { label = " EKIP ", bg = colors.lightBlue, fn = function() P.assignMenu(g) end },
    { label = " AYAR ", bg = colors.lightBlue, fn = function() P.settings(g) end },
  }, sx, sx + SW - 1)
  y = drawFlow(rows, y) + 1
  local act = 0
  for _ in pairs(g.ops) do act = act + 1 end
  text(sx, y, ("Damar: %d kaziliyor, %d sirada, %d atlandi"):format(act, #g.queue, g.stats.skipped), colors.lightGray, SW)
  y = y + 2
  text(sx, y, "TURTLE'LAR       yakit  is", colors.white, SW); y = y + 1
  for _, slot in ipairs(g:slotList()) do
    if y > H then break end
    if g.slots[slot] or slot == "leader" or slot == "M" then
      memberLine(g, slot, sx, y, SW)
      y = y + 1
    end
  end
  return y + 1
end

local function drawEmpty(ctl, sx, y, SW)
  text(sx, y, "Henuz ekip yok.", colors.yellow, SW); y = y + 2
  local free = ctl.freeTurtles()
  text(sx, y, ("Bosta: %d miner, %d loader"):format(#free.miner, #free.loader), colors.white, SW); y = y + 2
  for _, l in ipairs({ "1) Turtle'lari acin (install.lua)", "2) Karakol kurun (MENU > KARAKOLLAR)",
    "3) + YENI ile ekip olusturun", "4) BASLAT'a basin" }) do
    text(sx, y, l, colors.lightGray, SW); y = y + 1
  end
  y = y + 1
  bigBtn(sx, y, SW, "+ YENI EKIP", colors.lime, P.newMenu)
  return y + 2
end

local function drawMain(ctl, W, H)
  local mon = P.mon
  local list = tabs(ctl)
  local cur
  for _, t in ipairs(list) do if t.name == P.selName then cur = t end end
  if not cur and #list > 0 then cur = list[1]; P.selName = cur.name; P.sub = nil end
  local isSwarm = cur and getmetatable(cur.e) == ctl.Swarm
  local sub = isSwarm and P.sub and ctl.units[P.sub] or nil
  if isSwarm and P.sub and not sub then P.sub = nil end

  -- ust bar: sekmeler + [+ YENI] [MENU] + uyari sayaci; sigmayan alt satira kayar
  local bar = {}
  if W >= 60 then bar[1] = { label = "HIVEMIND", text = true, fg = colors.yellow } end
  for _, t in ipairs(list) do
    local al = entAlert(t.name)
    local bg = (t == cur) and colors.white or (al == "crit" and colors.red) or (al == "warn" and colors.orange) or colors.lightGray
    local mark = ctl.autoOn(t.e) and "*" or ""
    bar[#bar + 1] = { label = " " .. t.name .. mark .. " ", bg = bg, fn = function()
      P.selName = t.name; P.sub = nil; P.panX, P.panZ, P.pin = 0, 0, nil; P.follow = true
    end }
  end
  bar[#bar + 1] = { label = " + YENI ", bg = colors.cyan, fn = P.newMenu }
  bar[#bar + 1] = { label = " MENU ", bg = colors.lightBlue, fn = P.mainMenu }
  local n, top = Watch.summary()
  if n > 0 then
    bar[#bar + 1] = { label = (" ! %d UYARI "):format(n), bg = SEV_COLOR[top] or colors.orange, fn = P.alertsPage }
  elseif W >= 50 then
    bar[#bar + 1] = { label = "sorun yok", text = true, fg = colors.lime }
  end
  local barRows = flow(bar, 1, W)
  for r = 1, #barRows do
    mon.setCursorPos(1, r)
    mon.setBackgroundColor(colors.gray)
    mon.clearLine()
  end
  for i, row in ipairs(barRows) do
    for _, c in ipairs(row) do
      if c.it.text then text(c.x, i, c.it.label, c.it.fg, nil, colors.gray)
      else btn(c.x, i, c.it.label, c.it.bg, c.it.fn) end
    end
  end
  local top = #barRows

  -- dar monitorde harita gizlenir (MENU > HARITA)
  local SW = math.max(30, math.min(38, math.floor(W * 0.45)))
  P.compact = W - SW < 22
  local sx
  if P.compact then
    SW, sx = W - 2, 2
  else
    sx = W - SW + 1
  end

  local focus = sub or (cur and (isSwarm and cur.e:groupList()[1] or cur.e)) or nil
  P.focus = focus
  if not P.compact then drawMap(ctl, 1, top + 1, sx - 2, H - top) end

  local y = top + 1
  if not cur then y = drawEmpty(ctl, sx, y + 1, SW)
  elseif sub then y = drawGroup(ctl, sub, sx, y, SW, H)
  else y = drawTeam(ctl, cur.e, sx, y, SW, H) end

  -- kalan yere son olaylar
  local remain = H - y + 1
  if remain > 2 then
    text(sx, y, "Son olaylar", colors.gray, SW); y = y + 1
    local logs = ctl.logs
    local n = math.min(8, H - y + 1)
    for i = math.max(1, #logs - n + 1), #logs do
      text(sx, y, (logs[i]:gsub("^%S+ ", "")), colors.gray, SW); y = y + 1
    end
  end
  if P.flashMsg and U.now() < P.flashUntil then
    local lines = wrap("! " .. P.flashMsg, SW)
    local y0 = H - #lines + 1
    for i, l in ipairs(lines) do text(sx, y0 + i - 1, pad(l, SW), colors.white, SW, colors.red) end
  end
end

function P.draw(ctl)
  P.ctl = ctl
  local mon = P.mon
  local W, H = mon.getSize()
  P.buttons = {}
  mon.setBackgroundColor(colors.black)
  mon.clear()
  -- yeni sefer raporu: ekranda baska pencere yoksa kendiliginden ac
  while #P.stack > 0 and P.stack[#P.stack].closeAt and U.now() > P.stack[#P.stack].closeAt do P.pop() end
  if Score.unseen > 0 and #P.stack == 0 and #Score.reports > 0 then
    Score.unseen = 0
    Score.save()
    P.reportViewer(#Score.reports, nil, true)
  end
  local m = P.stack[#P.stack]
  if m then
    mon.setCursorPos(1, 1)
    mon.setBackgroundColor(colors.gray)
    mon.clearLine()
    local n, top = Watch.summary()
    local badge = n > 0 and (" ! %d UYARI "):format(n) or nil
    text(1, 1, " " .. m.title, colors.yellow, W - (badge and #badge + 1 or 0), colors.gray)
    if badge and m.title ~= "UYARILAR" then btn(W - #badge + 1, 1, badge, SEV_COLOR[top] or colors.orange, P.alertsPage) end
    if P.flashMsg and U.now() < P.flashUntil then text(1, 2, pad("! " .. P.flashMsg, W), colors.white, W, colors.red) end
    if m.draw then m.draw(m, W, H) else drawMenu(m, W, H) end
    return
  end
  drawMain(ctl, W, H)
end

function P.touch(ctl, x, y)
  local top = P.stack[#P.stack]
  if top and top.onTouch then top.onTouch() end
  for i = #P.buttons, 1, -1 do
    local b = P.buttons[i]
    if y == b.y and x >= b.x1 and x <= b.x2 then
      local ok, err = pcall(b.fn)
      if not ok then P.flash("Hata: " .. tostring(err)) end
      return
    end
  end
end

function P.run(ctl)
  P.ctl = ctl
  P.mon = peripheral.find("monitor")
  if not P.mon then
    ctl.log("Monitor bulunamadi, panel kapali")
    return
  end
  if P.mon.setTextScale then P.mon.setTextScale(0.5) end
  -- Not: R3.render cizim sirasinda yield eder (os.pullEvent("hm_render")); o arada gelen
  -- timer olayi yutulur. Bu yuzden her cizimden SONRA zamanlayici yeniden kurulur.
  local timer
  local function redraw()
    local ok, err = pcall(P.draw, ctl)
    if not ok then ctl.log("Panel cizim hatasi: " .. tostring(err)) end
    timer = os.startTimer(1)
  end
  redraw()
  while true do
    local ev, a, b, c = os.pullEvent()
    if ev == "timer" and a == timer then
      redraw()
    elseif ev == "monitor_touch" then
      P.touch(ctl, b, c)
      redraw()
    elseif ev == "monitor_resize" or ev == "peripheral" then
      P.mon = peripheral.find("monitor") or P.mon
    end
  end
end

return P
