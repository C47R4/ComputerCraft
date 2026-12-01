-- Monitor kontrol paneli (dokunmatik).
--
-- Ana ekran: sol tarafta harita, sagda secili surunun/grubun/solonun bilgileri ve dugmeleri.
-- Ust bar: sekmeler + [+] (yeni birim) [BLOK] (blok listeleri) [CEVHER] (harita istatistigi).
-- Klavye gerektiren her sey (isim, sayi) monitorde acilan dokunmatik klavyeyle girilir.
local U = require("lib.util")
local Map = require("lib.map")
local Blocks = require("lib.blocks")
local R3 = require("lib.render3d")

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
-- force: otomatik kazi kilidi acikken de calisan dugme (ornegin OTO KAPAT)
local function btn(x, y, label, bg, fn, force)
  local mon = P.mon
  mon.setCursorPos(x, y)
  mon.setBackgroundColor(bg)
  mon.setTextColor(fgFor(bg))
  mon.write(label)
  if not P.locked or force then
    P.buttons[#P.buttons + 1] = { x1 = x, x2 = x + #label - 1, y = y, fn = fn, label = label }
  end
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
  for i = 1, per do
    local it = items[(m.page - 1) * per + i]
    if not it then break end
    local y = y0 + i - 1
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

function P.confirm(question, cb, autoSafe)
  P.menu(question, {
    { label = "EVET", bg = colors.lime, fn = function() P.pop(); cb() end },
    { label = "HAYIR", bg = colors.red, fn = P.pop },
  }, { backLabel = " IPTAL ", autoSafe = autoSafe })
end

---------------------------------------------------------------- otomatik kazi
function P.autoMenu()
  local ctl = P.ctl
  local opts = {}
  local names = {}
  for n in pairs(ctl.swarms) do names[#names + 1] = n end
  table.sort(names)
  for _, n in ipairs(names) do
    local sw = ctl.swarms[n]
    opts[#opts + 1] = { label = ("SURU %-10s %d grup  karakol:%s"):format(n, #sw:groupList(), tostring(sw.outpost or "YOK")),
      value = n, bg = sw.outpost and colors.yellow or colors.gray }
  end
  names = {}
  for n, u in pairs(ctl.units) do if not u.parent then names[#names + 1] = n end end
  table.sort(names)
  for _, n in ipairs(names) do
    local u = ctl.units[n]
    opts[#opts + 1] = { label = ("%-4s %-10s karakol:%s"):format(u.kind == "solo" and "SOLO" or "GRUP", n, tostring(u.outpost or "YOK")),
      value = n, bg = u.outpost and colors.lime or colors.gray }
  end
  P.pick("Otomatik kazi: kim kazsin?", opts, function(name)
    local e = ctl.entity(name)
    local step = ctl.autoGeometry(e)
    P.confirm(("%s karakolun 5 blok altindan, 4 yon, %d blok kat araligi. Acilsin mi? (tuslar kilitlenir)"):format(name, step),
      function() try(ctl.autoStart(name)) end)
  end)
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
  length = "Rota uzunlugu", spread = "Kol araligi", detourMax = "Damar sapmasi",
  loaderRadius = "Loader yaricapi", veinMax = "Damar max blok", veinRadius = "Damar yaricapi",
  veinReach = "Damar menzili", veinTimeout = "Damar zaman asimi", stepTimeout = "Adim zaman asimi",
  fuelMargin = "Yakit payi", loaderFuelMin = "Loader yakit esigi", feedCount = "Aktarim miktari",
  helperDist = "Yardimci mesafe", offlineGrace = "Cevrimdisi bekleme",
  layerGap = "Katman araligi", maxLag = "Max adim farki",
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
    items[#items + 1] = { label = "Karakol: " .. tostring(e.outpost or "-") .. (inSwarm and "  (suruden)" or ""),
      fn = not inSwarm and function() attachMenu(e) end or nil, fg = colors.gray }
    items[#items + 1] = { label = "Baslangic: " .. o .. (locked("origin") and "  (suruden)" or ""),
      fn = not locked("origin") and function() originMenu(e) end or nil, fg = colors.gray }
    items[#items + 1] = { label = "Yon: " .. U.dirName(e.heading) .. (locked("heading") and "  (suruden)" or ""),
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
        label = ("%-20s %s%s"):format(CFG_LABEL[k] or k, tostring(e.cfg[k]), lk and "  (suruden)" or ""),
        fg = colors.gray,
        fn = not lk and function()
          P.prompt((CFG_LABEL[k] or k) .. " (" .. k .. ")", e.cfg[k], "number", function(v) try(ctl.setCfg(e, k, v)) end)
        end or nil,
      }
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

local function outpostEditor(o)
  local ctl = P.ctl
  P.menu("Karakol: " .. o.name, function()
    local users = {}
    for un, u in pairs(ctl.units) do if u.outpost == o.name and not u.parent then users[#users + 1] = un end end
    for sn, sw in pairs(ctl.swarms) do if sw.outpost == o.name then users[#users + 1] = "#" .. sn end end
    if o.server then
      local on = o.lastSeen and (U.now() - o.lastSeen) < 15
      local st = o.status or {}
      local items = {
        { label = ("Sunucu #%d  %s"):format(o.server, on and "cevrimici" or "CEVRIMDISI"), fg = on and colors.lime or colors.red },
        { label = "Dock: " .. U.key(o.pos) .. "  park yonu: " .. U.dirName(o.dir), fg = colors.lightGray },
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

local function assignForEntity(e)
  if getmetatable(e) == P.ctl.Swarm then
    local opts = {}
    for _, g in ipairs(e:groupList()) do opts[#opts + 1] = { label = g.name, value = g } end
    P.pick("Hangi grup?", opts, function(g) P.assignMenu(g) end)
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
    btn(x, y, " GOOD TO HAVE ", st.list == "good" and colors.lime or colors.gray, function() st.list = "good" end)
    y = y + 1
    text(12, y, st.list == "focus" and "aranir, damara kol gider, asla atilmaz"
      or "tutulur, sadece envanter tamamen dolunca atilir", colors.gray, W - 13)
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
    for _, list in ipairs({ "focus", "good" }) do
      items[#items + 1] = { label = list == "focus" and "FOCUS - aranir, asla atilmaz"
        or "GOOD TO HAVE - envanter dolunca atilir", fg = colors.yellow }
      for _, e in ipairs(Blocks.entries) do
        if e.list == list then
          items[#items + 1] = { label = "[" .. e.sym .. "] " .. e.name, bg = e.color, fn = function() blockEditor(e) end }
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

---------------------------------------------------------------- ana ekran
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

local function tabs(ctl)
  local r, sn, un = {}, {}, {}
  for n in pairs(ctl.swarms) do sn[#sn + 1] = n end
  for n, u in pairs(ctl.units) do if not u.parent then un[#un + 1] = n end end
  table.sort(sn); table.sort(un)
  for _, n in ipairs(sn) do r[#r + 1] = { name = n, e = ctl.swarms[n], label = "#" .. n } end
  for _, n in ipairs(un) do
    local u = ctl.units[n]
    r[#r + 1] = { name = n, e = u, label = (u.kind == "solo" and "." or "") .. n }
  end
  return r
end

local function actionButtons(ctl, e, sx, y, SW)
  local function act(a) return function() try(ctl.action(e, a)) end end
  local rows = flow({
    { label = "DEPLOY", bg = colors.yellow, fn = act("deploy") },
    { label = "START", bg = colors.lime, fn = act("start") },
    { label = "PAUSE", bg = colors.orange, fn = act("pause") },
    { label = "RECALL", bg = colors.magenta, fn = act("recall") },
    { label = "STOP", bg = colors.red, fn = act("stop") },
    { label = "FILL", bg = colors.cyan, fn = function() ctl.fill(e) end },
  }, sx, sx + SW - 1)
  return drawFlow(rows, y) + 1
end

local function manageButtons(ctl, e, sx, y, canDelete, SW)
  local items = {
    { label = "AYAR", bg = colors.lightBlue, fn = function() P.settings(e) end },
    { label = "ATA", bg = colors.lightBlue, fn = function() assignForEntity(e) end },
  }
  if canDelete then
    items[#items + 1] = { label = "SIFIRLA", bg = colors.orange, fn = function()
      P.confirm(e.name .. " rotasi sifirlansin mi? (bastan baslar)", function() try(ctl.resetRoute(e)) end)
    end }
    items[#items + 1] = { label = "SIL", bg = colors.red, fn = function()
      P.confirm(e.name .. " silinsin mi?", function()
        if try(ctl.delete(e)) then P.selName, P.sub = nil, nil end
      end)
    end }
  end
  return drawFlow(flow(items, sx, sx + SW - 1), y) + 1
end

local function drawUnit(ctl, u, sx, y, SW, H)
  if u.parent then
    btn(sx, y, "< " .. u.parent, colors.lightGray, function() P.sub = nil end)
    y = y + 1
  end
  text(sx, y, (u.kind == "solo" and "Solo: " or "Grup: ") .. u.name, colors.yellow, SW); y = y + 1
  text(sx, y, "Durum: " .. u.state, STATE_COLOR[u.state] or colors.white, SW); y = y + 1
  text(sx, y, u.msg or "", colors.lightGray, SW); y = y + 1
  text(sx, y, ("s=%d d=%d %s"):format(u.s, u.d, U.dirName(u.heading)), colors.lightGray, SW); y = y + 1
  text(sx, y, "Bas: " .. (u.origin and U.key(u.origin) or "(lider konumu)"), colors.lightGray, SW); y = y + 1
  local on, tot = u:onlineCount()
  text(sx, y, ("Uye: %d/%d  Rota: %d"):format(on, tot, u.cfg.length), colors.lightGray, SW); y = y + 2
  if not u.parent then y = actionButtons(ctl, u, sx, y, SW) end
  y = manageButtons(ctl, u, sx, y, not u.parent, SW)

  for _, slot in ipairs(u:slotList()) do
    if y >= H then break end
    local m = u:member(slot)
    local line, col
    if not m then
      line, col = ("%-6s --"):format(slot), colors.gray
    else
      local busy = u.busy[slot] and "*" or " "
      line = ("%-6s%s#%-3d F%-6s %s"):format(slot, busy, m.id, tostring(m.fuel or "?"), tostring(m.state or "?"))
      col = U.online(m) and (u.busy[slot] and colors.yellow or colors.lime) or colors.red
      if m.full then col = colors.orange end
    end
    text(sx, y, line, col, SW); y = y + 1
  end
  y = y + 1
  if y < H then
    local act = 0
    for _ in pairs(u.ops) do act = act + 1 end
    text(sx, y, ("Damar:%d Kuyruk:%d Atla:%d"):format(act, #u.queue, u.stats.skipped), colors.white, SW); y = y + 1
  end
  if y < H then text(sx, y, ("Toplam damar:%d Adim:%d"):format(u.stats.veins, u.stats.steps), colors.white, SW); y = y + 1 end
  return y
end

local function drawSwarm(ctl, sw, sx, y, SW, H)
  text(sx, y, "SURU: " .. sw.name, colors.yellow, SW); y = y + 1
  text(sx, y, "Durum: " .. sw.state, STATE_COLOR[sw.state] or colors.white, SW); y = y + 1
  text(sx, y, sw.msg or "", colors.lightGray, SW); y = y + 1
  text(sx, y, ("Rota:%d Kat arasi:%d Fark:%d"):format(sw.cfg.length, sw.cfg.layerGap, sw.cfg.maxLag), colors.lightGray, SW); y = y + 1
  text(sx, y, "Bas: " .. (sw.origin and U.key(sw.origin) or "(1. grup lideri)") .. " " .. U.dirName(sw.heading), colors.lightGray, SW); y = y + 2
  y = actionButtons(ctl, sw, sx, y, SW)
  y = manageButtons(ctl, sw, sx, y, true, SW)
  text(sx, y, "Katmanlar (dokun: detay)", colors.white, SW); y = y + 1
  local gs = sw:groupList()
  for i = #gs, 1, -1 do
    if y >= H then break end
    local g = gs[i]
    local on, tot = g:onlineCount()
    local act = 0
    for _ in pairs(g.ops) do act = act + 1 end
    local label = ("%d %-8s %-9s s%-4d %d/%d d%d"):format(i, g.name:sub(1, 8), g.state, g.s, on, tot, act)
    btn(sx, y, label:sub(1, SW), STATE_COLOR[g.state] or colors.lightGray, function() P.sub = g.name end)
    y = y + 1
  end
  return y + 1
end

local function drawMain(ctl, W, H)
  local mon = P.mon
  local list = tabs(ctl)
  local cur
  for _, t in ipairs(list) do if t.name == P.selName then cur = t end end
  if not cur and #list > 0 then cur = list[1]; P.selName = cur.name; P.sub = nil end
  local isSwarm = cur and getmetatable(cur.e) == ctl.Swarm
  local unit = cur and (isSwarm and (P.sub and ctl.units[P.sub]) or (not isSwarm and cur.e)) or nil
  if isSwarm and P.sub and not unit then P.sub = nil end

  -- ust bar: sekmeler + dugmeler; sigmayan alt satira kayar
  local bar = {}
  if W >= 60 then bar[1] = { label = "HIVEMIND", text = true, fg = colors.yellow } end
  for _, t in ipairs(list) do
    bar[#bar + 1] = { label = " " .. t.label .. " ", bg = t == cur and colors.lime or colors.lightGray, fn = function()
      P.selName = t.name; P.sub = nil; P.panX, P.panZ = 0, 0
    end }
  end
  bar[#bar + 1] = { label = " + ", bg = colors.cyan, fn = P.newMenu }
  bar[#bar + 1] = { label = " 3D ", bg = colors.lime, fn = P.view3d }
  bar[#bar + 1] = { label = " BLOK ", bg = colors.lightBlue, fn = P.blocksPage }
  bar[#bar + 1] = { label = " KARAKOL ", bg = colors.orange, fn = P.outpostsPage }
  bar[#bar + 1] = { label = " CEVHER ", bg = colors.lightBlue, fn = P.oresPage }
  local A = ctl.auto or {}
  if A.on then
    bar[#bar + 1] = { label = (" OTO: %s kat %d %s y=%s "):format(tostring(A.target), (A.level or 0) + 1,
      U.dirName(ctl.AUTO_DIRS[A.dir or 1] or 1), tostring(A.y or "?")), text = true, fg = colors.lime }
    bar[#bar + 1] = { label = " OTO KAPAT ", bg = colors.red, force = true, fn = function()
      P.confirm("Otomatik kazi kapatilsin mi? (turtle'lar su anki isine devam eder)",
        function() ctl.autoStop("panelden kapatildi") end, true)
    end }
  else
    bar[#bar + 1] = { label = " OTO ", bg = colors.magenta, fn = P.autoMenu }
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
      else btn(c.x, i, c.it.label, c.it.bg, c.it.fn, c.it.force) end
    end
  end
  local top = #barRows

  local SW = math.min(32, math.floor(W * 0.45))
  local mapW, mapH = W - SW - 1, H - top
  local sx = mapW + 2

  local focus = unit or (isSwarm and cur.e:groupList()[1]) or nil
  P.focus = focus
  local center
  if focus then
    local L = focus:member("leader")
    if L and L.pos then center = L.pos elseif focus.origin then center = focus.origin end
  end
  if not center then
    for _, m in pairs(ctl.members) do if m.pos then center = m.pos; break end end
  end
  center = center or { x = 0, y = 64, z = 0 }
  if P.follow or not P.y then P.y = center.y end
  local cx, cz = center.x + P.panX, center.z + P.panZ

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
  local x0, z0 = cx - math.floor(mapW / 2), cz - math.floor(mapH / 2)
  for row = 1, mapH do
    local z = z0 + row - 1
    local t, f, b = {}, {}, {}
    for col = 1, mapW do
      local xx = x0 + col - 1
      local ch, fg, bg = cellStyle(Map.get(xx, P.y, z))
      local o = occ[xx .. "," .. z]
      if o then ch, fg = o.c, o.fg; if bg == colors.gray then bg = colors.black end end
      t[col], f[col], b[col] = ch, hex(fg), hex(bg)
    end
    mon.setCursorPos(1, row + top)
    mon.blit(table.concat(t), table.concat(f), table.concat(b))
  end

  local y = top + 1
  if not cur then
    text(sx, y, "Birim yok. [+] ile olusturun.", colors.white, SW)
    y = y + 2
  elseif unit then
    y = drawUnit(ctl, unit, sx, y, SW, H)
  else
    y = drawSwarm(ctl, cur.e, sx, y, SW, H)
  end

  if y < H then
    y = y + 1
    local bx = btn(sx, y, "Y-", colors.lightGray, function() P.follow = false; P.y = P.y - 1 end)
    text(bx, y, ("Y=%d"):format(P.y), colors.white); bx = bx + 6
    bx = btn(bx, y, "Y+", colors.lightGray, function() P.follow = false; P.y = P.y + 1 end)
    btn(bx, y, P.follow and "TAKIP" or "takip", P.follow and colors.lime or colors.gray, function() P.follow = not P.follow end)
    y = y + 1
  end
  if y < H then
    local bx = btn(sx, y, "<", colors.lightGray, function() P.panX = P.panX - math.floor(mapW / 3) end)
    bx = btn(bx, y, "^", colors.lightGray, function() P.panZ = P.panZ - math.floor(mapH / 3) end)
    bx = btn(bx, y, "v", colors.lightGray, function() P.panZ = P.panZ + math.floor(mapH / 3) end)
    bx = btn(bx, y, ">", colors.lightGray, function() P.panX = P.panX + math.floor(mapW / 3) end)
    btn(bx, y, "ORTALA", colors.lightGray, function() P.panX, P.panZ = 0, 0; P.follow = true end)
    y = y + 2
  end
  local remain = H - y + 1
  if remain > 0 then
    local logs = ctl.logs
    for i = math.max(1, #logs - remain + 1), #logs do
      text(sx, y, logs[i], colors.lightGray, SW); y = y + 1
    end
  end
  if P.flashMsg and U.now() < P.flashUntil then
    -- dar monitorde kesilmesin: kelime kelime satirlara bol, alttan yukari yaz
    local lines, cur = {}, "!"
    for w in P.flashMsg:gmatch("%S+") do
      if #cur + 1 + #w > SW then lines[#lines + 1] = cur; cur = w else cur = cur .. " " .. w end
    end
    lines[#lines + 1] = cur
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
  -- otomatik kazi acikken sadece kilit-guvenli pencereler (OTO KAPAT onayi) acik kalabilir
  local auto = ctl.auto and ctl.auto.on
  if auto then
    while #P.stack > 0 and not P.stack[#P.stack].autoSafe do P.stack[#P.stack] = nil end
  end
  local m = P.stack[#P.stack]
  P.locked = auto and not (m and m.autoSafe)
  if m then
    mon.setCursorPos(1, 1)
    mon.setBackgroundColor(colors.gray)
    mon.clearLine()
    text(1, 1, " " .. m.title, colors.yellow, W, colors.gray)
    if P.flashMsg and U.now() < P.flashUntil then text(1, 2, pad("! " .. P.flashMsg, W), colors.white, W, colors.red) end
    if m.draw then m.draw(m, W, H) else drawMenu(m, W, H) end
    return
  end
  drawMain(ctl, W, H)
end

function P.touch(ctl, x, y)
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
