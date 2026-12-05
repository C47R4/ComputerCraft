-- Hover Motoru tablet kumandasi (cep bilgisayari; gelismis + ender modem onerilir)
-- Kullanim: tablet       -> kayitli araca baglan (yoksa arar)
--           tablet ara   -> yeniden arac ara
--
-- Dokunmatik: GAZ -/+ (kademeli, birakinca kalir), DUR, SOL/SAG, ASAGI/YUKARI ve TAKLA (basili tut),
--             CALISTIR/DURDUR, ACIL (1.5 sn icinde 2 kez).
-- Klavye: W/S ileri-geri (basili), A/D sol-sag, Space/Shift yukari-asagi, Q takla, T calistir/durdur,
--         K K acil, R gaz 0, Backspace arac degistir.

local PROTO = "hover_motor"
local CFG = "/hover_tablet.cfg"

local modem = peripheral.find("modem", function(_, m) return m.isWireless() end)
if not modem then error("Kablosuz/ender modem gerekli.", 0) end
rednet.open(peripheral.getName(modem))

local cfg = {}
if fs.exists(CFG) then
  local f = fs.open(CFG, "r"); cfg = textutils.unserialize(f.readAll()) or {}; f.close()
end
local function save() local f = fs.open(CFG, "w"); f.write(textutils.serialize(cfg)); f.close() end

local W, H = term.getSize()
local color = term.isColor()
local function col(c, bw) return color and c or bw end
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function round(v) return v >= 0 and math.floor(v + 0.5) or -math.floor(-v + 0.5) end

local function at(x, y, text, fg, bg)
  term.setCursorPos(x, y)
  if fg then term.setTextColor(fg) end
  if bg then term.setBackgroundColor(bg) end
  term.write(text)
end

-- ---------------------------------------------------------------- arac secimi
local function find()
  while true do
    term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear()
    at(1, 1, "Hover araniyor...", colors.white, colors.black)
    at(1, 2, "Bu tablet ID: " .. os.getComputerID())
    rednet.broadcast({ t = "find" }, PROTO)
    local list = {}
    local stop = os.startTimer(2)
    while true do
      local e, a, b, c = os.pullEvent()
      if e == "timer" and a == stop then break end
      if e == "rednet_message" and c == PROTO and type(b) == "table" and b.t == "here" then
        list[#list + 1] = { id = a, name = tostring(b.name) }
      end
    end
    term.clear()
    if #list == 0 then
      at(1, 1, "Arac bulunamadi.")
      at(1, 3, "Aracta 'hover' calisiyor mu,")
      at(1, 4, "bu tabletin ID'si izinli mi?")
      at(1, 6, "Dokun / tus: tekrar ara")
      repeat local e = os.pullEvent() until e == "mouse_click" or e == "key"
    else
      at(1, 1, "Arac sec:")
      for i, v in ipairs(list) do
        at(1, 2 + i, (" %d) %s #%d"):format(i, v.name, v.id), colors.black, colors.lightBlue)
        term.setBackgroundColor(colors.black)
      end
      while true do
        local e, a, b, c = os.pullEvent()
        local pick
        if e == "mouse_click" then pick = c - 2
        elseif e == "char" then pick = tonumber(a) end
        if pick and list[pick] then
          cfg.id, cfg.name = list[pick].id, list[pick].name
          save()
          return
        end
      end
    end
  end
end

if ({ ... })[1] == "ara" or not cfg.id then find() end

-- ---------------------------------------------------------------- kumanda
local gas = 0                  -- kademeli gaz (-1..1), tablet uzerinde kalir
local held = {}                -- basili klavye tuslari
local touch = nil              -- basili dokunmatik dugme
local tel, telAt = nil, -10
local note, noteAt = nil, 0

local KEYMAP = {
  [keys.w] = { "thr", 1 }, [keys.s] = { "thr", -1 },
  [keys.d] = { "turn", 1 }, [keys.a] = { "turn", -1 },
  [keys.space] = { "up", 1 }, [keys.leftShift] = { "up", -1 },
  [keys.q] = { "flip", 1 },
}

-- dugmeler: x1,y1,x2,y2 ekran boyuna gore yerlesir
local half = math.floor(W / 2)
local third = math.floor(W / 3)
local buttons = {
  { id = "gasDn", x1 = 1, x2 = third, y1 = 7, y2 = 9, label = "GAZ -", bg = colors.orange },
  { id = "gasZero", x1 = third + 2, x2 = W - third - 1, y1 = 7, y2 = 9, label = "DUR", bg = colors.lightGray },
  { id = "gasUp", x1 = W - third + 1, x2 = W, y1 = 7, y2 = 9, label = "GAZ +", bg = colors.lime },
  { id = "left", x1 = 1, x2 = half - 1, y1 = 11, y2 = 13, label = "< SOL", bg = colors.lightBlue, hold = { "turn", -1 } },
  { id = "right", x1 = half + 1, x2 = W, y1 = 11, y2 = 13, label = "SAG >", bg = colors.lightBlue, hold = { "turn", 1 } },
  { id = "down", x1 = 1, x2 = half - 1, y1 = 15, y2 = 16, label = "ASAGI", bg = colors.cyan, hold = { "up", -1 } },
  { id = "up", x1 = half + 1, x2 = W, y1 = 15, y2 = 16, label = "YUKARI", bg = colors.cyan, hold = { "up", 1 } },
  { id = "arm", x1 = 1, x2 = third, y1 = 18, y2 = 19, label = "CALISTIR", bg = colors.green },
  { id = "flip", x1 = third + 2, x2 = W - third - 1, y1 = 18, y2 = 19, label = "TAKLA", bg = colors.purple, hold = { "flip", 1 } },
  { id = "kill", x1 = W - third + 1, x2 = W, y1 = 18, y2 = 19, label = "ACIL", bg = colors.red },
}
-- kucuk ekranda (H<20) dugmeleri yukari sik
if H < 20 then
  local shift = 20 - H
  for _, b in ipairs(buttons) do
    if b.y1 > 10 then b.y1 = math.max(b.y1 - shift, 1); b.y2 = math.max(b.y2 - shift, b.y1) end
  end
end

local function linked() return tel and os.clock() - telAt < 2 end

local function command()
  local c = { t = "cmd", thr = gas, turn = 0, up = 0, flip = 0 }
  local keyThr = 0
  for k in pairs(held) do
    local m = KEYMAP[k]
    if m[1] == "thr" then keyThr = keyThr + m[2] else c[m[1]] = c[m[1]] + m[2] end
  end
  if keyThr ~= 0 then c.thr = keyThr end -- W/S basiliyken gazi gecersiz kilar
  if touch and touch.hold then c[touch.hold[1]] = c[touch.hold[1]] + touch.hold[2] end
  c.thr, c.turn, c.up = clamp(c.thr, -1, 1), clamp(c.turn, -1, 1), clamp(c.up, -1, 1)
  return c
end
local function send() rednet.send(cfg.id, command(), PROTO) end
local function act(a) rednet.send(cfg.id, { t = "act", a = a }, PROTO) end
local function say(t) note, noteAt = t, os.clock() end

local function press(b)
  if b.id == "gasUp" then gas = clamp(round((gas + 0.25) * 4) / 4, -1, 1)
  elseif b.id == "gasDn" then gas = clamp(round((gas - 0.25) * 4) / 4, -1, 1)
  elseif b.id == "gasZero" then gas = 0
  elseif b.id == "arm" then act("arm")
  elseif b.id == "kill" then act("kill") end
end

local function drawButton(b, active)
  local bg = col(active and colors.white or b.bg, active and colors.white or colors.gray)
  term.setBackgroundColor(bg)
  for y = b.y1, b.y2 do at(b.x1, y, string.rep(" ", b.x2 - b.x1 + 1)) end
  local label = b.label
  if b.id == "arm" and tel and tel.armed and not tel.stopping then label = "DURDUR" end
  local w = b.x2 - b.x1 + 1
  at(b.x1 + math.max(0, math.floor((w - #label) / 2)), math.floor((b.y1 + b.y2) / 2), label:sub(1, w), colors.black, bg)
end

local function draw()
  term.setBackgroundColor(colors.black); term.clear()
  at(1, 1, string.rep(" ", W), colors.black, col(colors.orange, colors.white))
  at(1, 1, ("HOVER %s #%d"):format(cfg.name or "?", cfg.id):sub(1, W), colors.black, col(colors.orange, colors.white))
  term.setBackgroundColor(colors.black)
  if not linked() then
    at(1, 2, "Baglanti yok...", col(colors.red, colors.white))
  else
    local state = tel.armed and (tel.stopping and "DURUYOR" or "CALISIYOR") or "KAPALI"
    at(1, 2, state, col(tel.armed and colors.lime or colors.lightGray, colors.white))
    at(W - 11, 2, ("yuks. %3d"):format(round(tel.base or 0)), colors.white)
    at(1, 3, ("Hiz %s"):format(tel.vf and ("%+.1f m/s"):format(tel.vf) or "-"), colors.white)
    if tel.up then
      local o = tel.up >= 0.5 and "DUZ" or (tel.up <= -0.5 and "TERS" or "YAN")
      at(W - #o - 6, 3, "Durus " .. o, col(tel.up >= 0.5 and colors.white or colors.yellow, colors.white))
    end
    at(1, 4, ("Itici Y%d I%+d S%+d"):format(round(tel.lift or 0), round(tel.fwd or 0), round(tel.side or 0)):sub(1, W), colors.white)
  end
  -- gaz cubugu
  at(1, 5, ("Gaz %+4d%%"):format(round(gas * 100)), colors.white)
  local bx, bw = 11, W - 11
  local mid = bx + math.floor(bw / 2)
  for i = 0, bw - 1 do
    local x = bx + i
    local v = (x - mid) / (bw / 2)
    local on = (gas > 0 and v > 0 and v <= gas + 1e-6) or (gas < 0 and v < 0 and v >= gas - 1e-6)
    at(x, 5, x == mid and "|" or (on and " " or "-"), colors.gray, on and col(gas > 0 and colors.lime or colors.orange, colors.white) or colors.black)
  end
  term.setBackgroundColor(colors.black)
  for _, b in ipairs(buttons) do drawButton(b, touch == b) end
  term.setBackgroundColor(colors.black)
  local line = (note and os.clock() - noteAt < 3) and note or (linked() and (tel.msg or "") ~= "" and tel.msg) or "WASD Spc/Shf Q T K R"
  at(1, H, tostring(line):sub(1, W), colors.lightGray, colors.black)
end

local function hit(x, y)
  for _, b in ipairs(buttons) do
    if x >= b.x1 and x <= b.x2 and y >= b.y1 and y <= b.y2 then return b end
  end
end

local tick = os.startTimer(0.2)
draw()
while true do
  local e, a, b, c = os.pullEvent()
  if e == "mouse_click" then
    local btn = hit(b, c)
    if btn then
      touch = btn
      if not btn.hold then press(btn) end
      send(); draw()
    end
  elseif e == "mouse_up" then
    if touch then touch = nil; send(); draw() end
  elseif e == "key" and not b then
    if KEYMAP[a] then held[a] = true; send()
    elseif a == keys.t then act("arm")
    elseif a == keys.k then act("kill")
    elseif a == keys.r then gas = 0; send()
    elseif a == keys.backspace then
      gas, held, touch = 0, {}, nil
      find(); tel = nil; tick = os.startTimer(0.2)
    end
    draw()
  elseif e == "key_up" then
    if held[a] then held[a] = nil; send() end
  elseif e == "rednet_message" and a == cfg.id and c == PROTO and type(b) == "table" and b.t == "tel" then
    tel, telAt = b, os.clock()
  elseif e == "timer" and a == tick then
    -- baglanti koptuysa gaz sifirlanir: geri gelince arac kendiliginden gitmesin
    if tel and not linked() and gas ~= 0 then gas = 0; say("Baglanti koptu: gaz 0") end
    send()
    draw()
    tick = os.startTimer(0.2)
  end
end
