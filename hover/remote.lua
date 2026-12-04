-- Hover Arac kumandasi (cep bilgisayari, ender modem onerilir)
-- Kullanim: remote       -> kayitli araca baglan (yoksa arar)
--           remote ara   -> yeniden arac ara
--
-- Tuslar: W/S ileri-geri, A/D don, Q/E havada takla, Space/Shift yukari/asagi it,
--         Ctrl+Space / Ctrl+Shift burnu kaldir/indir, Alt turbo, T calistir/kapat,
--         R/F yukseklik +/-, K K acil durdurma

local PROTO = "hover_arac"
local CFG = "/hover_remote.cfg"

local modem = peripheral.find("modem", function(_, m) return m.isWireless() end)
if not modem then error("Kablosuz/ender modem gerekli.", 0) end
rednet.open(peripheral.getName(modem))

local cfg = {}
if fs.exists(CFG) then
  local f = fs.open(CFG, "r"); cfg = textutils.unserialize(f.readAll()) or {}; f.close()
end
local function save() local f = fs.open(CFG, "w"); f.write(textutils.serialize(cfg)); f.close() end

local function find()
  print("Arac araniyor... (bu kumandanin ID'si: " .. os.getComputerID() .. ")")
  rednet.broadcast({ t = "find" }, PROTO)
  local list = {}
  local stop = os.startTimer(2)
  while true do
    local e, a, b, c = os.pullEvent()
    if e == "timer" and a == stop then break end
    if e == "rednet_message" and c == PROTO and type(b) == "table" and b.t == "here" then
      list[#list + 1] = { id = a, name = b.name }
      print(#list .. ") " .. tostring(b.name) .. " #" .. a)
    end
  end
  if #list == 0 then error("Arac bulunamadi. Aracta 'hover' calisiyor mu, ID izinli mi?", 0) end
  local pick = 1
  if #list > 1 then write("Secim: "); pick = tonumber(read()) or 1 end
  cfg.id, cfg.name = list[pick].id, list[pick].name
  save()
end

if ({ ... })[1] == "ara" or not cfg.id then find() end

local KEYMAP = {
  [keys.w] = { "fwd", 1 }, [keys.s] = { "fwd", -1 },
  [keys.d] = { "turn", 1 }, [keys.a] = { "turn", -1 },
  [keys.e] = { "roll", 1 }, [keys.q] = { "roll", -1 },
  [keys.space] = { "vert", 1 }, [keys.leftShift] = { "vert", -1 },
  [keys.leftCtrl] = { "ctrl", true }, [keys.leftAlt] = { "boost", true },
}
local ACT = { [keys.t] = "arm", [keys.k] = "kill", [keys.r] = "liftUp", [keys.f] = "liftDown" }
local held, tel, telAt = {}, nil, -10

local function send()
  local cmd = { t = "cmd", fwd = 0, turn = 0, roll = 0, vert = 0, ctrl = false, boost = false }
  for k in pairs(held) do
    local m = KEYMAP[k]
    if m[2] == true then cmd[m[1]] = true else cmd[m[1]] = cmd[m[1]] + m[2] end
  end
  rednet.send(cfg.id, cmd, PROTO)
end

-- ekran silinmeden satir satir yazilir (titremesin)
local drawn = 0
local function draw()
  local W, H = term.getSize()
  local lines = {}
  local function print(t) lines[#lines + 1] = t end
  print((cfg.name or "hover") .. " #" .. cfg.id)
  if not tel or os.clock() - telAt > 2 then
    print("Baglanti yok...")
  else
    print((tel.armed and "CALISIYOR" or "KAPALI") .. ((tel.up or 1) < 0 and "  SIRT USTU" or ""))
    print(string.format("Takla %+.0f  Burun %+.0f", tel.phi or 0, tel.pitch or 0))
    if tel.hold then
      print(string.format("Yerden %s  hedef %.1f", tel.clear and string.format("%.1f", tel.clear) or "?", tel.hold))
    else
      print(string.format("Kaldirma %s RPM", tostring(tel.lift)))
    end
    if tel.jumping then print(tostring(tel.jumping)) end
    if tel.msg and tel.msg ~= "" then print("> " .. tel.msg) end
  end
  print("")
  print("W/S ileri  A/D don")
  print("Q/E takla  T calistir")
  print("Space/Shift yukari/asagi")
  print("Ctrl+Space/Shift burun")
  print("Alt turbo")
  print("R/F yukseklik +/-")
  print("K K acil")
  for i = 1, math.max(#lines, drawn) do
    if i > H then break end
    term.setCursorPos(1, i); term.clearLine()
    if lines[i] then term.write(lines[i]:sub(1, W)) end
  end
  drawn = #lines
end

local tick = os.startTimer(0.1)
local frame = 0
term.clear()
draw()
while true do
  local e, a, b, c = os.pullEvent()
  if e == "key" and not b then
    if KEYMAP[a] then held[a] = true; send()
    elseif ACT[a] then rednet.send(cfg.id, { t = "act", a = ACT[a] }, PROTO) end
  elseif e == "key_up" then
    if held[a] then held[a] = nil; send() end
  elseif e == "rednet_message" and a == cfg.id and c == PROTO and type(b) == "table" and b.t == "tel" then
    tel, telAt = b, os.clock()
  elseif e == "timer" and a == tick then
    send()
    frame = frame + 1
    if frame % 3 == 0 then draw() end
    tick = os.startTimer(0.1)
  end
end
