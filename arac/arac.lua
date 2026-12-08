-- Thruster'li arac kontrolu (CC: Redstone Link Bridge ile)
-- Kullanim:
--   arac            : bu bilgisayarin klavyesiyle sur (bridge bu bilgisayara degmeli)
--   arac test       : her thruster'i sirayla 2 sn calistir (yerlesimi kontrol)
--   arac kumanda ID : cep bilgisayarindan sur (ID = bridge'li bilgisayarin ID'si)
-- Tuslar: W/A/S/D yon, Space yuksel (dordu birden), 1-9 guc, X hepsini durdur, Q cikis

---------------- AYARLAR ----------------
-- Tum thruster'larda 1. slot ayni esya (araci tanimlar); 2. slot thruster'a gore degisir.
local ARAC = "minecraft:feather"
local FREKANS = {
  on   = "minecraft:white_wool",
  arka = "minecraft:black_wool",
  sol  = "minecraft:red_wool",
  sag  = "minecraft:blue_wool",
}
-- Thruster havayi duvardan DISARI ufler, arac ters yone itilir:
-- ileri gitmek icin ARKA thruster calisir. Arac ters gidiyorsa true yapin.
local TERS = false
local PROTOKOL = "arac"
-----------------------------------------

local args = { ... }
local THR = { "on", "arka", "sol", "sag" }

-- Hangi tus hangi thruster'i calistirir
local function tusHaritasi()
  local m = { w = "arka", s = "on", a = "sag", d = "sol" }
  if TERS then m = { w = "on", s = "arka", a = "sol", d = "sag" } end
  return m
end

local function guc(n) return math.floor(n * 15 / 9 + 0.5) end

---------------- KUMANDA (cep) ----------------
local function modemAc()
  local m = peripheral.find("modem", function(_, p) return p.isWireless() end)
  assert(m, "Kablosuz/ender modem yok")
  rednet.open(peripheral.getName(m))
end

if args[1] == "kumanda" then
  local hedef = tonumber(args[2])
  assert(hedef, "Kullanim: arac kumanda <bilgisayar ID>")
  modemAc()
  local basili, seviye = {}, 9
  local adlar = { [keys.w] = "w", [keys.a] = "a", [keys.s] = "s", [keys.d] = "d", [keys.space] = "space" }
  local function ciz()
    term.clear(); term.setCursorPos(1, 1)
    print("ARAC KUMANDA -> #" .. hedef)
    print("W/A/S/D yon, Space yuksel")
    print("1-9 guc, X dur, Q cikis")
    print(""); print("Guc: " .. seviye .. "/9 (" .. guc(seviye) .. ")")
  end
  ciz()
  local zam = os.startTimer(0.2)
  while true do
    local e, k = os.pullEvent()
    if e == "key" then
      if k == keys.q then rednet.send(hedef, { dur = true }, PROTOKOL); break
      elseif k == keys.x then basili = {}; rednet.send(hedef, { dur = true }, PROTOKOL)
      elseif adlar[k] then basili[adlar[k]] = true
      end
    elseif e == "char" and tonumber(k) and tonumber(k) >= 1 then seviye = tonumber(k); ciz()
    elseif e == "key_up" and adlar[k] then basili[adlar[k]] = nil
    elseif e == "timer" and k == zam then
      rednet.send(hedef, { tus = basili, seviye = seviye }, PROTOKOL)
      zam = os.startTimer(0.2)
    end
  end
  term.clear(); term.setCursorPos(1, 1)
  return
end

---------------- ARAC (bridge'li bilgisayar) ----------------
local bridge = peripheral.find("redstone_link_bridge")
assert(bridge, "redstone_link_bridge bulunamadi")

local son = {}
local function ayarla(cikis)
  for _, t in ipairs(THR) do
    local v = cikis[t] or 0
    if son[t] ~= v then
      bridge.sendLinkSignal(ARAC, FREKANS[t], v)
      son[t] = v
    end
  end
end
local function hepsiniKapat()
  for _, t in ipairs(THR) do bridge.sendLinkSignal(ARAC, FREKANS[t], 0) end
  pcall(bridge.clearAll)
  son = {}
end

if args[1] == "test" then
  hepsiniKapat()
  for _, t in ipairs(THR) do
    print(("%-5s thruster calisiyor (%s + %s)"):format(t:upper(), ARAC, FREKANS[t]))
    ayarla({ [t] = 15 }); os.sleep(2)
    ayarla({}); os.sleep(1)
  end
  hepsiniKapat()
  print("Test bitti.")
  return
end

local function cikisHesapla(basili, seviye)
  local g, c, harita = guc(seviye), {}, tusHaritasi()
  for tus, t in pairs(harita) do if basili[tus] then c[t] = g end end
  if basili.space then for _, t in ipairs(THR) do c[t] = g end end
  return c
end

local yerel, uzak, uzakZaman = {}, nil, 0
local seviye = 9
pcall(modemAc)

local function ciz(c)
  term.clear(); term.setCursorPos(1, 1)
  print("ARAC  (ID " .. os.getComputerID() .. ")")
  print("W/A/S/D yon, Space yuksel, 1-9 guc")
  print("X dur, Q cikis" .. (TERS and "   [TERS]" or ""))
  print("")
  print("Guc: " .. seviye .. "/9")
  for _, t in ipairs(THR) do print(("  %-5s %2d"):format(t, c[t] or 0)) end
  if uzak then print(""); print("Kumanda bagli") end
end

local adlar = { [keys.w] = "w", [keys.a] = "a", [keys.s] = "s", [keys.d] = "d", [keys.space] = "space" }

local ok, err = pcall(function()
  hepsiniKapat()
  local zam = os.startTimer(0.1)
  local onceki = ""
  while true do
    local e, a, b, c = os.pullEventRaw()
    if e == "terminate" then break
    elseif e == "key" then
      if a == keys.q then break
      elseif a == keys.x then yerel = {}; uzak = nil
      elseif adlar[a] then yerel[adlar[a]] = true end
    elseif e == "char" and tonumber(a) and tonumber(a) >= 1 then seviye = tonumber(a)
    elseif e == "key_up" and adlar[a] then yerel[adlar[a]] = nil
    elseif e == "rednet_message" and c == PROTOKOL and type(b) == "table" then
      if b.dur then uzak = nil
      elseif b.tus then uzak = b; uzakZaman = os.clock() end
    elseif e == "timer" and a == zam then
      if uzak and os.clock() - uzakZaman > 0.8 then uzak = nil end -- kumanda koptu: dur
      local cik
      if uzak then cik = cikisHesapla(uzak.tus, uzak.seviye or 9)
      else cik = cikisHesapla(yerel, seviye) end
      ayarla(cik)
      local imza = textutils.serialize(cik) .. seviye .. tostring(uzak ~= nil)
      if imza ~= onceki then ciz(cik); onceki = imza end
      zam = os.startTimer(0.1)
    end
  end
end)
hepsiniKapat()
term.clear(); term.setCursorPos(1, 1)
print("Thruster'lar durduruldu.")
if not ok then printError(err) end
