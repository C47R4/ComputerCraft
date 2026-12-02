-- Kargo Drone kumandasi (cep bilgisayari, ender modem onerilir)
-- Kullanim: remote            -> kayitli drone'a baglan (yoksa arar)
--           remote ara        -> yeniden drone ara
--
-- Tuslar: WASD hareket, Q/E don, Space yuksel, Shift alcal,
--         T kalk/in, K K acil durdurma, G otopilot, Z/X vinc
--         C drone'u yanima cagir (GPS gerekir), H eve gonder, J dronun yerini ev yap

local PROTO = "kargo_drone"
local CFG = "/remote.cfg"

local modem = peripheral.find("modem", function(_, m) return m.isWireless() end)
if not modem then error("Kablosuz/ender modem gerekli.", 0) end
rednet.open(peripheral.getName(modem))

local cfg = {}
if fs.exists(CFG) then
  local f = fs.open(CFG, "r"); cfg = textutils.unserialize(f.readAll()) or {}; f.close()
end
local function save() local f = fs.open(CFG, "w"); f.write(textutils.serialize(cfg)); f.close() end

local function find()
  print("Drone araniyor... (bu kumandanin ID'si: " .. os.getComputerID() .. ")")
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
  if #list == 0 then error("Drone bulunamadi. Drone'da 'drone' calisiyor mu, ID izinli mi?", 0) end
  local pick = 1
  if #list > 1 then write("Secim: "); pick = tonumber(read()) or 1 end
  cfg.drone, cfg.name = list[pick].id, list[pick].name
  save()
end

if ({ ... })[1] == "ara" or not cfg.drone then find() end

local KEYMAP = {
  [keys.w] = { "fwd", 1 }, [keys.s] = { "fwd", -1 },
  [keys.d] = { "side", 1 }, [keys.a] = { "side", -1 },
  [keys.e] = { "yaw", 1 }, [keys.q] = { "yaw", -1 },
  [keys.space] = { "up", 1 }, [keys.leftShift] = { "up", -1 },
  [keys.z] = { "winch", 1 }, [keys.x] = { "winch", -1 },
}
local ACT = { [keys.t] = "arm", [keys.k] = "kill", [keys.g] = "auto", [keys.h] = "home", [keys.l] = "log",
  [keys.j] = "sethome" }
local MODES = { manuel = "manuel", auto = "otopilot", land = "inis", travel = "yolda" }
local held, tel, telAt, note, myPos = {}, nil, 0, nil, nil

local function send()
  local cmd = { t = "cmd", fwd = 0, side = 0, up = 0, yaw = 0, winch = 0 }
  for k in pairs(held) do local m = KEYMAP[k]; cmd[m[1]] = cmd[m[1]] + m[2] end
  rednet.send(cfg.drone, cmd, PROTO)
end

local function draw()
  term.clear(); term.setCursorPos(1, 1)
  print((cfg.name or "drone") .. " #" .. cfg.drone)
  if not tel or os.clock() - telAt > 2 then
    print("Baglanti yok...")
  else
    print((tel.armed and "AKTIF" or "KAPALI") .. "  " .. (MODES[tel.mode] or tostring(tel.mode)))
    print(string.format("Irtifa %.1f", tel.alt or 0))
    print(string.format("Vz %+.1f  ileri %s", tel.vz or 0, tel.vf and string.format("%+.1f", tel.vf) or "-"))
    print(string.format("Burun %+.0f Yatis %+.0f", tel.pitch or 0, tel.roll or 0))
    if tel.dist then print(string.format("Hedef %.0f m", tel.dist)) end
    if tel.pos and myPos then
      print(string.format("Bana uzaklik %.0f m", math.sqrt((tel.pos.x - myPos.x) ^ 2 + (tel.pos.z - myPos.z) ^ 2)))
    end
    if tel.msg and tel.msg ~= "" then print("> " .. tel.msg) end
  end
  print("")
  print("WASD QE Space/Shift")
  print("T kalk/in  KK acil")
  print("G oto  Z/X vinc")
  print("C yanima cagir  H eve")
  print("J ev kaydet  L kayit")
  if note then print(note) end
end

local function loop()
  local tick = os.startTimer(0.1)
  local frame = 0
  while true do
    local e, a, b, c = os.pullEvent()
    if e == "key" and not b then
      if KEYMAP[a] then held[a] = true; send()
      elseif ACT[a] then rednet.send(cfg.drone, { t = "act", a = ACT[a] }, PROTO)
      elseif a == keys.c then
        note = "Konum aliniyor..."; draw()
        local x, y, z = gps.locate(2)
        -- gps beklerken gelen tus/zamanlayici olaylari kaybolur: sifirla
        held = {}
        tick = os.startTimer(0.1)
        if x then
          myPos = { x = x, y = y, z = z }
          rednet.send(cfg.drone, { t = "act", a = "call", x = x, y = y, z = z }, PROTO)
          note = string.format("Cagrildi: %d %d %d", math.floor(x), math.floor(y), math.floor(z))
        else
          note = "GPS konumu alinamadi"
        end
        draw()
      end
    elseif e == "key_up" then
      if held[a] then held[a] = nil; send() end
    elseif e == "rednet_message" and a == cfg.drone and c == PROTO and type(b) == "table" and b.t == "tel" then
      tel, telAt = b, os.clock()
    elseif e == "timer" and a == tick then
      send()
      frame = frame + 1
      if frame % 3 == 0 then draw() end
      tick = os.startTimer(0.1)
    end
  end
end

draw()
loop()
