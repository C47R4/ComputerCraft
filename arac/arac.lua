-- 4 duvarinda "+" thruster olan gemi kontrolu (CC: Redstone Link Bridge ile)
-- Her thruster'da 4 meme var (45 derece disa egik); her memenin yanindaki
-- redstone link sinyal alinca o meme ufler (0-15). Gemide toplam 16 meme.
-- Kullanim:
--   arac            : bu bilgisayarin klavyesiyle sur (bridge bu bilgisayara degmeli)
--   arac test       : 16 link'i sirayla calistir (yerlesim kontrolu)
--   arac ayar       : itis yonunu ogren (gemi yukselmeli; yukselmezse ters cevirir)
--   arac kumanda ID : cep bilgisayarindan sur (ID = bridge'li bilgisayarin ID'si)

---------------- FREKANSLAR ----------------
-- 1. slot: hangi duvardaki thruster ; 2. slot: thruster'in hangi tarafindaki link
-- (taraflar geminin yonlerine gore: ust/alt/on/arka/sol/sag)
local THRUSTER = {
  on   = "minecraft:white_wool",
  arka = "minecraft:black_wool",
  sol  = "minecraft:red_wool",
  sag  = "minecraft:blue_wool",
}
local TARAF = {
  ust  = "minecraft:feather",
  alt  = "minecraft:stone",
  on   = "minecraft:arrow",
  arka = "minecraft:bone",
  sol  = "minecraft:red_dye",
  sag  = "minecraft:blue_dye",
}
local PROTOKOL = "arac"
local CFG = "/arac.cfg"
--------------------------------------------

local args = { ... }

-- Gemi eksenleri: x = ileri, y = sag, z = yukari
local YON = {
  on = { 1, 0, 0 }, arka = { -1, 0, 0 }, sag = { 0, 1, 0 }, sol = { 0, -1, 0 },
  ust = { 0, 0, 1 }, alt = { 0, 0, -1 },
}
local DUVARLAR = { "on", "arka", "sol", "sag" }
local TARAFLAR = { "ust", "alt", "on", "arka", "sol", "sag" }
local ADLAR = { on = "ON", arka = "ARKA", sol = "SOL", sag = "SAG", ust = "UST", alt = "ALT" }

local function cfgOku()
  if fs.exists(CFG) then
    local f = fs.open(CFG, "r"); local t = textutils.unserialize(f.readAll()); f.close()
    if type(t) == "table" then return t end
  end
  return { ters = true } -- varsayilan: hava memeden cikar, gemi ters yone itilir
end
local function cfgYaz(t)
  local f = fs.open(CFG, "w"); f.write(textutils.serialize(t)); f.close()
end

local function capraz(a, b)
  return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end

-- 16 memenin listesi ve her birinin gemiye etkisi:
-- [ileri, sag, yukari, yuvarlanma, yunuslama, donme]
local function memeler(ters)
  local m = {}
  local k = 1 / math.sqrt(2)
  local s = ters and -1 or 1
  for _, d in ipairs(DUVARLAR) do
    local n = YON[d]
    for _, t in ipairs(TARAFLAR) do
      local tv = YON[t]
      if n[1] * tv[1] + n[2] * tv[2] + n[3] * tv[3] == 0 then -- duvara dik taraflar
        local f = { s * k * (n[1] + tv[1]), s * k * (n[2] + tv[2]), s * k * (n[3] + tv[3]) }
        local tq = capraz(n, f) -- thruster duvarin ortasinda (r = n)
        m[#m + 1] = { duvar = d, taraf = t, etki = { f[1], f[2], f[3], tq[1], tq[2], tq[3] } }
      end
    end
  end
  return m
end

local AGIRLIK = { 1, 1, 1, 2, 2, 1 } -- yuvarlanma/yunuslama sifir tutulsun diye agir

-- Istenen hareketi (6 eksen) 16 memeye dagit: 0 <= u <= 1, en kucuk kareler
local function dagit(M, hedef)
  local n = #M
  local u, L = {}, 0.02
  for j = 1, n do
    u[j] = 0
    for i = 1, 6 do L = L + (AGIRLIK[i] * M[j].etki[i]) ^ 2 end
  end
  local adim = 1 / L
  for _ = 1, 150 do
    local r = {}
    for i = 1, 6 do
      local v = -hedef[i]
      for j = 1, n do v = v + M[j].etki[i] * u[j] end
      r[i] = v * AGIRLIK[i] * AGIRLIK[i]
    end
    for j = 1, n do
      local g = 0.01 * u[j]
      for i = 1, 6 do g = g + M[j].etki[i] * r[i] end
      local x = u[j] - adim * g
      u[j] = x < 0 and 0 or (x > 1 and 1 or x)
    end
  end
  return u
end

-- Her eksende tam guc = o yone itebilen memelerin toplami
local function kapasite(M)
  local c = {}
  for i = 1, 6 do
    c[i] = 0
    for _, m in ipairs(M) do if m.etki[i] > 0 then c[i] = c[i] + m.etki[i] end end
  end
  return c
end

---------------- tus durumundan komut ----------------
local TUS = {
  [keys.w] = "w", [keys.s] = "s", [keys.a] = "a", [keys.d] = "d",
  [keys.q] = "q", [keys.e] = "e", [keys.space] = "space", [keys.leftShift] = "shift",
}

-- dondurur: { ileri, sag, yukari, 0, 0, donme } (-1..1)
local function komut(b, guc, taban)
  local function ek(p, n) return (b[p] and 1 or 0) - (b[n] and 1 or 0) end
  local up = taban + ek("space", "shift") * guc
  if up > 1 then up = 1 elseif up < -1 then up = -1 end
  return { ek("w", "s") * guc, ek("d", "a") * guc, up, 0, 0, ek("e", "q") * guc }
end

local YARDIM = {
  "W/S ileri-geri  A/D yana kay",
  "Q/E don  Space/Shift yuksel-alcal",
  "R/F sabit kaldirma +/-  1-9 guc",
  "X hepsi dur  Backspace cikis",
}

---------------- KUMANDA (cep) ----------------
local function modemAc()
  local m = peripheral.find("modem", function(_, p) return p.isWireless() end)
  assert(m, "Kablosuz/ender modem yok")
  rednet.open(peripheral.getName(m))
end

local function surucu(gonder, ciz)
  -- ortak klavye dongusu; gonder(durum) her 0.1 sn cagrilir
  local d = { tus = {}, guc = 9, taban = 0 }
  local zam = os.startTimer(0.1)
  while true do
    local e, a = os.pullEventRaw()
    if e == "terminate" or (e == "key" and a == keys.backspace) then return
    elseif e == "key" then
      if a == keys.x then d.tus = {}; d.taban = 0
      elseif a == keys.r then d.taban = math.min(15, d.taban + 1)
      elseif a == keys.f then d.taban = math.max(0, d.taban - 1)
      elseif TUS[a] then d.tus[TUS[a]] = true end
    elseif e == "key_up" and TUS[a] then d.tus[TUS[a]] = nil
    elseif e == "char" and tonumber(a) and tonumber(a) >= 1 then d.guc = tonumber(a)
    elseif e == "timer" and a == zam then
      gonder(d); ciz(d)
      zam = os.startTimer(0.1)
    end
  end
end

if args[1] == "kumanda" then
  local hedef = tonumber(args[2])
  assert(hedef, "Kullanim: arac kumanda <bilgisayar ID>")
  modemAc()
  local onceki
  surucu(function(d) rednet.send(hedef, d, PROTOKOL) end, function(d)
    local imza = d.guc .. "/" .. d.taban
    if imza == onceki then return end
    onceki = imza
    term.clear(); term.setCursorPos(1, 1)
    print("ARAC KUMANDA -> #" .. hedef); print("")
    for _, s in ipairs(YARDIM) do print(s) end
    print(""); print("Guc: " .. d.guc .. "/9   Sabit kaldirma: " .. d.taban .. "/15")
  end)
  rednet.send(hedef, { dur = true }, PROTOKOL)
  term.clear(); term.setCursorPos(1, 1)
  return
end

---------------- GEMI (bridge'li bilgisayar) ----------------
local bridge = peripheral.find("redstone_link_bridge")
assert(bridge, "redstone_link_bridge bulunamadi")

local cfg = cfgOku()
local M = memeler(cfg.ters)
local CAP = kapasite(M)

local son = {}
local function yaz(m, v)
  local key = m.duvar .. "/" .. m.taraf
  if son[key] ~= v then
    bridge.sendLinkSignal(THRUSTER[m.duvar], TARAF[m.taraf], v)
    son[key] = v
  end
end
local function hepsiniKapat()
  for _, m in ipairs(M) do bridge.sendLinkSignal(THRUSTER[m.duvar], TARAF[m.taraf], 0) end
  pcall(bridge.clearAll)
  son = {}
end
local function uygula(hedef01)
  local h = {}
  for i = 1, 6 do h[i] = hedef01[i] * CAP[i] end
  local u = dagit(M, h)
  local cik = {}
  for j, m in ipairs(M) do
    local v = math.floor(u[j] * 15 + 0.5)
    yaz(m, v); cik[j] = v
  end
  return cik
end

if args[1] == "test" then
  hepsiniKapat()
  print("Her link 2 sn guc 8 ile calisir.")
  for _, m in ipairs(M) do
    print(("%-4s thruster, %-4s taraf"):format(ADLAR[m.duvar], ADLAR[m.taraf]))
    yaz(m, 8); os.sleep(2); yaz(m, 0); os.sleep(0.5)
  end
  hepsiniKapat()
  print("Test bitti.")
  return
end

if args[1] == "ayar" then
  print("Gemi yerde/serbest olsun. 2 sn 'yuksel' komutu verilecek.")
  print("Enter ile basla"); read()
  hepsiniKapat()
  uygula({ 0, 0, 1, 0, 0, 0 }); os.sleep(2); hepsiniKapat()
  write("Gemi yukari gitti mi? (e/h) ")
  local c = read():lower()
  if c == "h" then cfg.ters = not cfg.ters; cfgYaz(cfg); print("Itis yonu ters cevrildi, kaydedildi.")
  else cfgYaz(cfg); print("Tamam, kaydedildi.") end
  return
end

pcall(modemAc)
local uzak, uzakZaman = nil, 0
local yerel
local onceki = ""

local function ekran(d, kaynak)
  local imza = d.guc .. "/" .. d.taban .. kaynak
  if imza == onceki then return end
  onceki = imza
  term.clear(); term.setCursorPos(1, 1)
  print("ARAC  (ID " .. os.getComputerID() .. ")" .. (cfg.ters and "" or "  [itis ters]"))
  print("")
  for _, s in ipairs(YARDIM) do print(s) end
  print("")
  print("Guc: " .. d.guc .. "/9   Sabit kaldirma: " .. d.taban .. "/15")
  print("Kontrol: " .. kaynak)
end

local ok, err = pcall(function()
  hepsiniKapat()
  -- kumandadan gelen mesajlari ayri dinle
  local function dinle()
    while true do
      local _, msg = rednet.receive(PROTOKOL)
      if type(msg) == "table" then
        if msg.dur then uzak = nil
        elseif msg.tus then uzak = msg; uzakZaman = os.clock() end
      end
    end
  end
  local function sur()
    surucu(function(d)
      yerel = d
      if uzak and os.clock() - uzakZaman > 0.8 then uzak = nil end -- kumanda koptu: dur
      local s = uzak or d
      uygula(komut(s.tus or {}, (s.guc or 9) / 9, (s.taban or 0) / 15))
    end, function(d) ekran(uzak or d, uzak and "kumanda" or "klavye") end)
  end
  if rednet.isOpen() then parallel.waitForAny(sur, dinle) else sur() end
end)
hepsiniKapat()
term.clear(); term.setCursorPos(1, 1)
print("Thruster'lar durduruldu.")
if not ok then printError(err) end
