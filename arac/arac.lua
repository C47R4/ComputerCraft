-- 4 duvarinda "+" thruster olan gemi kontrolu (CC: Redstone Link Bridge ile)
-- Her thruster'da 4 meme var (45 derece disa egik); her memenin yanindaki
-- redstone link sinyal alinca o meme ufler (0-15). Gemide toplam 16 meme.
-- Kullanim:
--   arac            : bu bilgisayarin klavyesiyle sur (bridge bu bilgisayara degmeli)
--                     Basladigi yukseklikten 2 blok yukarida havada durur (GPS ile).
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

-- Yukseklik tutma
local BASLANGIC_YUKSEKLIK = 2   -- baslarken bulundugu yerden kac blok yukari ciksin
local YUKSELME_HIZI = 2         -- Space/Ctrl basiliyken hedef yukseklik (blok/sn)
local KP = 0.08                -- hedefe uzaklik basina kaldirma
local KD = 0.08                -- dikey hiz basina fren
local KI = 0.05                 -- havada kalma gucunu ogrenme hizi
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
  [keys.q] = "q", [keys.e] = "e", [keys.space] = "space", [keys.leftCtrl] = "ctrl", [keys.rightCtrl] = "ctrl", [keys.leftShift] = "ctrl",
}

-- dondurur: { ileri, sag, yukari, 0, 0, donme } (-1..1); yukari'yi gemi tarafi hesaplar
local function komut(b, guc, up)
  local function ek(p, n) return (b[p] and 1 or 0) - (b[n] and 1 or 0) end
  if up > 1 then up = 1 elseif up < -1 then up = -1 end
  return { ek("w", "s") * guc, ek("d", "a") * guc, up, 0, 0, ek("e", "q") * guc }
end

local YARDIM = {
  "W/S ileri-geri  A/D yana kay",
  "Q/E don  Space / Ctrl(Shift) yuksel-alcal",
  "1-9 guc  X acil dur  H burada tut",
  "Backspace cikis",
}

---------------- KUMANDA (cep) ----------------
local function modemAc()
  local m = peripheral.find("modem", function(_, p) return p.isWireless() end)
  assert(m, "Kablosuz/ender modem yok")
  rednet.open(peripheral.getName(m))
end

local function surucu(gonder, ciz)
  -- ortak klavye dongusu; gonder(durum) her 0.1 sn cagrilir
  local d = { tus = {}, guc = 9, olay = 0 }
  local zam = os.startTimer(0.1)
  while true do
    local e, a = os.pullEventRaw()
    if e == "terminate" or (e == "key" and a == keys.backspace) then return
    elseif e == "key" then
      -- X / H: sayac + komut (kumandadan gelen mesaj kaybolsa da bir kez uygulanir)
      if a == keys.x then d.tus = {}; d.olay = d.olay + 1; d.son = "x"
      elseif a == keys.h then d.olay = d.olay + 1; d.son = "h"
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
    local imza = tostring(d.guc)
    if imza == onceki then return end
    onceki = imza
    term.clear(); term.setCursorPos(1, 1)
    print("ARAC KUMANDA -> #" .. hedef); print("")
    for _, s in ipairs(YARDIM) do print(s) end
    print(""); print("Guc: " .. d.guc .. "/9")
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

-- Link sinyali tazelenmezse sonuyor: her adimda (0.1 sn) 16 sinyalin hepsi yeniden gonderilir.
local function yaz(m, v)
  bridge.sendLinkSignal(THRUSTER[m.duvar], TARAF[m.taraf], v)
end
local function hepsiniKapat()
  for _, m in ipairs(M) do bridge.sendLinkSignal(THRUSTER[m.duvar], TARAF[m.taraf], 0) end
  pcall(bridge.clearAll)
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
    for _ = 1, 20 do yaz(m, 8); os.sleep(0.1) end
    yaz(m, 0); os.sleep(0.5)
  end
  hepsiniKapat()
  print("Test bitti.")
  return
end

if args[1] == "ayar" then
  print("Gemi yerde/serbest olsun. 2 sn 'yuksel' komutu verilecek.")
  print("Enter ile basla"); read()
  hepsiniKapat()
  for _ = 1, 20 do uygula({ 0, 0, 1, 0, 0, 0 }); os.sleep(0.1) end
  hepsiniKapat()
  write("Gemi yukari gitti mi? (e/h) ")
  local c = read():lower()
  if c == "h" then cfg.ters = not cfg.ters; cfgYaz(cfg); print("Itis yonu ters cevrildi, kaydedildi.")
  else cfgYaz(cfg); print("Tamam, kaydedildi.") end
  return
end

---------------- konum (yukseklik) ----------------
-- Gemideki bilgisayarin kendi konumu uzak "plot" koordinatinda olabilir; sirayla
-- CC: Sable, Astrocompass, GPS denenir.
local function yukseklikOku()
  local sl = rawget(_G, "sublevel")
  if type(sl) == "table" and sl.getLogicalPose then
    local ok, pose = pcall(sl.getLogicalPose)
    if ok and type(pose) == "table" and type(pose.position) == "table"
      and type(pose.position.y) == "number" then return pose.position.y, "cc_sable" end
  end
  local ac = rawget(_G, "astrocompass") or rawget(_G, "ac")
  if type(ac) == "table" and ac.getCoord then
    local ok, a, b = pcall(ac.getCoord)
    if ok and type(a) == "table" then b = a.y or a[2] end
    if ok and type(b) == "number" then return b, "astrocompass" end
  end
  local _, y = gps.locate(0.5)
  if y then return y, "gps" end
  return nil, "konum yok"
end

local K = { kaynak = "?" } -- son okunan yukseklik: y, t (zaman), vy (dikey hiz)
local function konumDongusu()
  while true do
    local y, src = yukseklikOku()
    local t = os.clock()
    K.kaynak = src
    if y then
      if K.y and t > K.t then
        local v = (y - K.y) / (t - K.t)
        K.vy = K.vy and (K.vy * 0.5 + v * 0.5) or v
      end
      K.y, K.t = y, t
    end
    os.sleep(0.1)
  end
end

---------------- surus ----------------
pcall(modemAc)
local uzak, uzakZaman = nil, 0
local onceki = ""
local tut = { acik = false, durdu = false, hedef = nil, hover = cfg.hover or 0.3, olay = {} }

local function ekran(d, kaynak, up)
  local imza = table.concat({ d.guc, kaynak, tostring(tut.acik), tostring(tut.durdu), tut.hedef and math.floor(tut.hedef * 10) or "-",
    K.y and math.floor(K.y * 10) or "-", K.kaynak, math.floor(up * 20) }, "/")
  if imza == onceki then return end
  onceki = imza
  term.clear(); term.setCursorPos(1, 1)
  print("ARAC  (ID " .. os.getComputerID() .. ")" .. (cfg.ters and "" or "  [itis ters]"))
  print("")
  for _, s in ipairs(YARDIM) do print(s) end
  print("")
  print("Guc: " .. d.guc .. "/9   Kontrol: " .. kaynak)
  print(("Yukseklik: %s  (%s)"):format(K.y and ("%.1f"):format(K.y) or "?", K.kaynak))
  if tut.acik then print(("Hedef: %.1f   Kaldirma: %d%%"):format(tut.hedef, math.floor(up * 100 + 0.5)))
  elseif tut.durdu then print("ACIL DURDU: thruster'lar kapali (H ile devam)")
  else print("Yukseklik tutma KAPALI (H ile ac)") end
end

-- d: tus durumu (klavye ya da kumanda); her 0.1 sn
local function adim(d, dt, kaynak)
  -- X / H olaylari (kaynak basina sayac; ilk goruste sadece kaydedilir)
  if tut.olay[kaynak] == nil then tut.olay[kaynak] = d.olay or 0 end
  if d.olay and d.olay ~= tut.olay[kaynak] then
    tut.olay[kaynak] = d.olay
    if d.son == "x" then tut.acik = false; tut.durdu = true; hepsiniKapat()
    elseif d.son == "h" then
      tut.durdu = false
      if K.y then tut.acik = true; tut.hedef = K.y end
    end
  end
  if tut.durdu then return 0 end
  local b = d.tus or {}
  local yon = (b.space and 1 or 0) - (b.ctrl and 1 or 0)
  local up = 0
  if tut.acik then
    local yas = K.t and os.clock() - K.t or 99
    if yas < 1 then
      tut.hedef = tut.hedef + yon * YUKSELME_HIZI * dt
      local hata = tut.hedef - K.y
      tut.hover = math.max(0, math.min(1, tut.hover + KI * hata * dt))
      up = tut.hover + KP * hata - KD * (K.vy or 0)
    elseif yas < 3 then up = tut.hover           -- konum kisa sure gelmedi: oldugu gibi
    else up = tut.hover - 0.15 end              -- uzun sure yok: yavasca alcal
  else
    up = yon * (d.guc or 9) / 9                  -- tutma kapali: elle
  end
  uygula(komut(b, (d.guc or 9) / 9, up))
  return up
end

local ok, err = pcall(function()
  hepsiniKapat()
  -- ilk konumu bekle (en fazla 5 sn), hedef = 2 blok yukari
  term.clear(); term.setCursorPos(1, 1); print("Konum bekleniyor...")
  local bitis = os.clock() + 5
  while os.clock() < bitis do
    local y, src = yukseklikOku()
    if y then K.y, K.t, K.kaynak = y, os.clock(), src; break end
    os.sleep(0.2)
  end
  if K.y then tut.acik = true; tut.hedef = K.y + BASLANGIC_YUKSEKLIK
  else print("Konum alinamadi: yukseklik tutma kapali."); os.sleep(2) end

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
      if uzak and os.clock() - uzakZaman > 0.8 then uzak = nil end -- kumanda koptu: tuslar birakilir
      local s, kaynak = uzak or d, uzak and "kumanda" or "klavye"
      local up = adim(s, 0.1, kaynak)
      ekran(s, kaynak, up)
    end, function() end)
  end
  local isler = { sur, konumDongusu }
  if rednet.isOpen() then isler[#isler + 1] = dinle end
  parallel.waitForAny(table.unpack(isler))
end)
hepsiniKapat()
if tut.hover then cfg.hover = tut.hover; cfgYaz(cfg) end
term.clear(); term.setCursorPos(1, 1)
print("Thruster'lar durduruldu.")
if not ok then printError(err) end
