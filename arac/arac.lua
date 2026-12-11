-- 4 duvarinda "+" thruster olan gemi kontrolu (CC: Redstone Link Bridge ile)
-- Her thruster'da 4 meme var (45 derece disa egik); her memenin yanindaki
-- redstone link sinyal alinca o meme ufler (0-15). Gemide toplam 16 meme.
-- Kullanim:
--   arac            : sur. Basladigi yukseklikten 2 blok yukari cikip havada durur,
--                     gimbal sensoru varsa gemiyi duz tutar.
--   arac kur        : sensorleri bul, geminin on yonunu sor
--   arac esle       : Redstone Relay yuzlerini linklerle esle (bridge yerine relay)
--   arac sinyal     : bridge'i olc: sinyal kalici mi, ayni anda kac cift calisiyor
--   arac test       : 16 link'i sirayla calistir (yerlesim kontrolu)
--   arac ayar       : itis yonunu ogren (gemi yukselmeli; yukselmezse ters cevirir)
--   arac kumanda ID : cep bilgisayarindan sur (ID = gemideki bilgisayarin ID'si)
--   arac panel      : kontrol paneli (Create Redstone Link) frekanslarini ayarla ve dene
--   arac panel test : panel sinyallerini canli goster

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
-- Kontrol paneli: her tus bir Redstone Link frekansina sinyal yollar, bilgisayar bunu
-- bridge ile okur. Varsayilan frekanslar (panelde bunlari kurun ya da "arac panel" ile
-- degistirin). Thruster frekanslariyla AYNI cift olmamali.
local PANEL_SIRA = { "ileri", "geri", "sol", "sag", "donSol", "donSag", "yuksel", "alcal", "dur", "tut", "denge" }
local PANEL_VARSAYILAN = {
  ileri  = { "minecraft:compass", "minecraft:arrow" },
  geri   = { "minecraft:compass", "minecraft:bone" },
  sol    = { "minecraft:compass", "minecraft:red_dye" },
  sag    = { "minecraft:compass", "minecraft:blue_dye" },
  donSol = { "minecraft:compass", "minecraft:red_wool" },
  donSag = { "minecraft:compass", "minecraft:blue_wool" },
  yuksel = { "minecraft:compass", "minecraft:feather" },
  alcal  = { "minecraft:compass", "minecraft:stone" },
  dur    = { "minecraft:compass", "minecraft:tnt" },
  tut    = { "minecraft:compass", "minecraft:anvil" },
  denge  = { "minecraft:compass", "minecraft:slime_ball" },
}
local PANEL_AD = {
  ileri = "Ileri (W)", geri = "Geri (S)", sol = "Sola kay (A)", sag = "Saga kay (D)",
  donSol = "Sola don (Q)", donSag = "Saga don (E)", yuksel = "Yuksel (Space)", alcal = "Alcal (Shift)",
  dur = "Acil dur (X)", tut = "Burada tut (H)", denge = "Denge ac/kapa (G)",
}
-- surekli basili tutulanlar -> surus tusu; digerleri basildigi an bir kez (olay)
local PANEL_TUS = { ileri = "w", geri = "s", sol = "a", sag = "d", donSol = "q", donSag = "e",
  yuksel = "space", alcal = "ctrl" }
local PANEL_OLAY = { dur = "x", tut = "h", denge = "g" }
local PANEL_ANALOG = true -- panel sinyal gucu (1-15) hareketin gucu olsun; false: her sinyal tam guc

local PROTOKOL = "arac"
local CFG = "/arac.cfg"

---------------- AYARLAR ----------------
-- Yukseklik tutma
local BASLANGIC_YUKSEKLIK = 2   -- baslarken bulundugu yerden kac blok yukari ciksin
local YUKSELME_HIZI = 2         -- Space/Ctrl basiliyken hedef yukseklik (blok/sn)
local KP = 0.08                 -- hedefe uzaklik basina kaldirma
local KD = 0.08                 -- dikey hiz basina fren
local KI = 0.05                 -- havada kalma gucunu ogrenme hizi
-- Denge (gimbal sensoru): gemi yatinca ters tarafi kaldirir
local DENGE_P = 0.04            -- derece basina (25 derecede tam guc)
local DENGE_D = 0.02            -- derece/sn basina (yatma hizini frenler)
local DENGE_I = 0.02            -- surekli yatiksa (agirlik dengesiz) yavasca duzeltir
local DEVRILDI = 60             -- bu kadar dereceden fazla yatarsa thruster'lar kapanir
-----------------------------------------

local args = { ... }

-- Gemi eksenleri: x = ileri, y = sag, z = yukari
local YON = {
  on = { 1, 0, 0 }, arka = { -1, 0, 0 }, sag = { 0, 1, 0 }, sol = { 0, -1, 0 },
  ust = { 0, 0, 1 }, alt = { 0, 0, -1 },
}
local DUVARLAR = { "on", "arka", "sol", "sag" }
local TARAFLAR = { "ust", "alt", "on", "arka", "sol", "sag" }
local ADLAR = { on = "ON", arka = "ARKA", sol = "SOL", sag = "SAG", ust = "UST", alt = "ALT" }
local FACING = { north = { 0, 0, -1 }, south = { 0, 0, 1 }, east = { 1, 0, 0 }, west = { -1, 0, 0 } }

local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end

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
-- [ileri, sag, yukari, yuvarlanma(sag taraf yukari +), yunuslama(burun asagi +), donme(saga +)]
local function memeler(ters)
  local m = {}
  local k = 1 / math.sqrt(2)
  local s = ters and -1 or 1
  for _, d in ipairs(DUVARLAR) do
    local n = YON[d]
    for _, t in ipairs(TARAFLAR) do
      local tv = YON[t]
      if dot(n, tv) == 0 then -- duvara dik taraflar
        local f = { s * k * (n[1] + tv[1]), s * k * (n[2] + tv[2]), s * k * (n[3] + tv[3]) }
        local tq = capraz(n, f) -- thruster duvarin ortasinda (r = n)
        m[#m + 1] = { duvar = d, taraf = t, etki = { f[1], f[2], f[3], tq[1], tq[2], tq[3] } }
      end
    end
  end
  return m
end

local AGIRLIK = { 1, 1, 1, 2, 2, 1 } -- yuvarlanma/yunuslama oncelikli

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
      u[j] = clamp(u[j] - adim * g, 0, 1)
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

---------------- klavye ----------------
local TUS = {
  [keys.w] = "w", [keys.s] = "s", [keys.a] = "a", [keys.d] = "d",
  [keys.q] = "q", [keys.e] = "e", [keys.space] = "space",
  [keys.leftCtrl] = "ctrl", [keys.rightCtrl] = "ctrl", [keys.leftShift] = "ctrl",
}

local YARDIM = {
  "W/S ileri-geri  A/D yana kay",
  "Q/E don  Space / Ctrl(Shift) yuksel-alcal",
  "1-9 guc  X acil dur  H burada tut",
  "G denge ac/kapa  -/= denge  [/] yukseklik",
  "Backspace cikis   (kontrol paneli: arac panel)",
}

-- Sadece tuslari dinler, d'yi gunceller. Ayri korutinde calisir: baska isler
-- (peripheral cagrilari) olay kacirsa bile tus birakma (key_up) kaybolmaz.
-- Canli ayar: - / = denge sertligi, [ / ] yukseklik sertligi
local AYAR_TUSU = { ["-"] = "d-", ["="] = "d+", ["+"] = "d+", ["["] = "y-", ["]"] = "y+" }

local function klavye(d)
  while true do
    local e, a = os.pullEventRaw()
    if e == "terminate" or (e == "key" and a == keys.backspace) then return
    elseif e == "key" then
      -- X / H: sayac + komut (kumandadan gelen mesaj kaybolsa da bir kez uygulanir)
      if a == keys.x then d.tus = {}; d.olay = d.olay + 1; d.son = "x"
      elseif a == keys.h then d.olay = d.olay + 1; d.son = "h"
      elseif a == keys.g then d.olay = d.olay + 1; d.son = "g"
      elseif TUS[a] then d.tus[TUS[a]] = true end
    elseif e == "key_up" and TUS[a] then d.tus[TUS[a]] = nil
    elseif e == "char" and tonumber(a) and tonumber(a) >= 1 then d.guc = tonumber(a)
    elseif e == "char" and AYAR_TUSU[a] then d.olay = d.olay + 1; d.son = AYAR_TUSU[a]
    end
  end
end
local function yeniDurum() return { tus = {}, guc = 9, olay = 0 } end

local function modemAc()
  local m = peripheral.find("modem", function(_, p) return p.isWireless() end)
  assert(m, "Kablosuz/ender modem yok")
  rednet.open(peripheral.getName(m))
end

---------------- KUMANDA (cep) ----------------
if args[1] == "kumanda" then
  local hedef = tonumber(args[2])
  assert(hedef, "Kullanim: arac kumanda <bilgisayar ID>")
  modemAc()
  local d = yeniDurum()
  local durum = {} -- gemiden gelen bilgi
  local function gonder()
    while true do
      rednet.send(hedef, d, PROTOKOL)
      os.sleep(0.1)
    end
  end
  local function dinle()
    while true do
      local id, msg = rednet.receive(PROTOKOL .. "_durum")
      if id == hedef and type(msg) == "table" then durum = msg; durum.zaman = os.clock() end
    end
  end
  local function ciz()
    while true do
      term.clear(); term.setCursorPos(1, 1)
      print("ARAC KUMANDA -> #" .. hedef); print("")
      for _, s in ipairs(YARDIM) do print(s) end
      print(""); print("Guc: " .. d.guc .. "/9")
      if durum.zaman and os.clock() - durum.zaman < 2 then
        for _, l in ipairs(durum.satir or {}) do print(l) end
      else print("Gemiden bilgi yok") end
      os.sleep(0.3)
    end
  end
  parallel.waitForAny(function() klavye(d) end, gonder, dinle, ciz)
  rednet.send(hedef, { dur = true }, PROTOKOL)
  term.clear(); term.setCursorPos(1, 1)
  return
end

---------------- GEMI ----------------
local cfg = cfgOku()
local M = memeler(cfg.ters)
local CAP = kapasite(M)

-- Cikis: Redstone Relay (onerilen) ya da bridge.
-- Relay: her yuzune verici (transmitter) modunda Create Redstone Link konur; relay'in
-- verdigi sinyal kalicidir. "arac esle" hangi yuzun hangi link oldugunu bulur ve kaydeder.
local bridge = peripheral.find("redstone_link_bridge")
local RELAY_TIP = { "redstone_relay", "redstoneIntegrator", "redstone_integrator" }
local function relaylar()
  local t = {}
  for _, n in ipairs(peripheral.getNames()) do
    for _, tip in ipairs(RELAY_TIP) do
      if peripheral.hasType(n, tip) then t[#t + 1] = n; break end
    end
  end
  table.sort(t)
  return t
end
local HARITA = cfg.harita -- ["on/alt"] = { relay adi, yuz }
if args[1] ~= "esle" then
  assert(HARITA or bridge, "Ne relay eslemesi ne de redstone_link_bridge var. Once: arac esle")
end
-- 0: sadece degisince gonder; >0: o kadar sn'de bir hepsini tekrar gonder (sadece bridge)
-- Kisisel bridge modu (mods/ccredstonelinkbridge): sinyal kalici, toplu setSignals, watchdog.
local KISISEL = (not HARITA) and bridge ~= nil and bridge.setSignals ~= nil
local TAZELE = (HARITA or KISISEL) and 0 or (cfg.tazele or 0)

local function ham(m, v)
  local key = m.duvar .. "/" .. m.taraf
  if HARITA then
    local h = HARITA[key]
    if h then pcall(peripheral.call, h[1], "setAnalogOutput", h[2], v) end
  else
    bridge.sendLinkSignal(THRUSTER[m.duvar], TARAF[m.taraf], v)
  end
end

-- Peripheral cagrilarini ayni anda yap (her biri bir oyun tick'i bekleyebilir; sirayla
-- 16 cagri ~0.8 sn surer, paralelde ~1 tick)
local function paralel(isler)
  if #isler == 1 then isler[1]() elseif #isler > 1 then parallel.waitForAll(table.unpack(isler)) end
end

local son, sonTazeleme = {}, 0
local ISTENEN, gondericiVar = {}, false
local function yaz(m, v, zorla)
  local key = m.duvar .. "/" .. m.taraf
  if zorla or son[key] ~= v then
    ham(m, v)
    son[key] = v
  end
end
local function hepsiniKapat()
  ISTENEN = {}
  if KISISEL then
    bridge.clearAll()
    son = {}
    return
  end
  local isler = {}
  for _, m in ipairs(M) do isler[#isler + 1] = function() ham(m, 0) end end
  paralel(isler)
  if not HARITA and bridge and bridge.clearAll then pcall(bridge.clearAll) end
  son = {}
end
-- Bridge sinyali tutmuyor: TAZELE > 0 ise 0'dan buyuk sinyaller surekli tekrar gonderilir
-- (0 olanlar sadece degisince; zaten kendiliginden soner). Surus sirasinda bunu ayri bir
-- korutin (gonderici) her tick yapar; hesap beklenmez.
local sonCagri = 0
local function gonderTur()
  if KISISEL then
    -- degisenleri tek cagride gonder; degisen yoksa watchdog'u ayakta tut
    local liste = {}
    for _, m in ipairs(M) do
      local key = m.duvar .. "/" .. m.taraf
      local v = ISTENEN[key] or 0
      if son[key] ~= v then
        son[key] = v
        liste[#liste + 1] = { THRUSTER[m.duvar], TARAF[m.taraf], v }
      end
    end
    if #liste > 0 then bridge.setSignals(liste); sonCagri = os.clock()
    elseif os.clock() - sonCagri > 0.4 then bridge.getWatchdog(); sonCagri = os.clock() end
    return #liste
  end
  local isler = {}
  for _, m in ipairs(M) do
    local key = m.duvar .. "/" .. m.taraf
    local v = ISTENEN[key] or 0
    if son[key] ~= v or (TAZELE > 0 and v > 0) then
      son[key] = v
      isler[#isler + 1] = function() ham(m, v) end
    end
  end
  paralel(isler)
  return #isler
end
local function gonderici()
  while true do
    gonderTur()
    os.sleep(0.05) -- her turda en az bir tick bekle
  end
end
local function uygula(hedef01)
  local h = {}
  for i = 1, 6 do h[i] = clamp(hedef01[i], -1, 1) * CAP[i] end
  local u = dagit(M, h)
  local yeni = {}
  for j, m in ipairs(M) do yeni[m.duvar .. "/" .. m.taraf] = math.floor(u[j] * 15 + 0.5) end
  ISTENEN = yeni
  if not gondericiVar then gonderTur() end
end

---------------- KONTROL PANELI ----------------
local function panelFrek()
  local p = {}
  for _, a in ipairs(PANEL_SIRA) do
    local c = cfg.panel and cfg.panel[a]
    if c == nil then c = PANEL_VARSAYILAN[a] end
    if c then p[a] = c end -- false: kullanilmiyor
  end
  return p
end
local PANEL = bridge and panelFrek() or {}

-- Panelin butun frekanslarini ayni anda oku (her okuma bir tick bekler): { ileri = 0..15, ... }
local function panelOku()
  local sonuc, isler = {}, {}
  for a, f in pairs(PANEL) do
    isler[#isler + 1] = function()
      local ok, v = pcall(bridge.getLinkSignal, f[1], f[2])
      sonuc[a] = (ok and type(v) == "number") and v or 0
    end
  end
  paralel(isler)
  return sonuc
end

local function kisa(id) return (id:gsub("^minecraft:", "")) end

local function panelCanli()
  term.clear(); term.setCursorPos(1, 1)
  print("Panelde tuslara basin; Enter ile cikis."); print("")
  local function goster()
    local _, y0 = term.getCursorPos()
    while true do
      local v = panelOku()
      term.setCursorPos(1, y0)
      for _, a in ipairs(PANEL_SIRA) do
        term.clearLine()
        if PANEL[a] then
          local g = v[a] or 0
          print(("%-17s %2d %s"):format(PANEL_AD[a], g, ("#"):rep(g)))
        else print(("%-17s  - (yok)"):format(PANEL_AD[a])) end
      end
      os.sleep(0.1)
    end
  end
  local function bekle() repeat local _, k = os.pullEvent("key") until k == keys.enter or k == keys.backspace end
  parallel.waitForAny(goster, bekle)
end

if args[1] == "panel" then
  assert(bridge, "Panel sinyallerini okumak icin redstone_link_bridge gerekli")
  if args[2] ~= "test" then
    print("Her komut icin panelin yolladigi Redstone Link")
    print("frekansini yazin: 1. ve 2. slot esyasi, ornek:")
    print("  compass arrow")
    print("Enter: oldugu gibi   -: kullanma")
    print("")
    local yeni = {}
    for _, a in ipairs(PANEL_SIRA) do
      local f = PANEL[a]
      while true do
        write(("%s [%s]: "):format(PANEL_AD[a], f and (kisa(f[1]) .. " " .. kisa(f[2])) or "-"))
        local c = read():lower()
        if c == "" then yeni[a] = f or false; break end
        if c == "-" then yeni[a] = false; break end
        local x, y = c:match("^(%S+)%s+(%S+)$")
        if x then
          if not x:find(":") then x = "minecraft:" .. x end
          if not y:find(":") then y = "minecraft:" .. y end
          local ok, err = pcall(bridge.getLinkSignal, x, y)
          if ok then yeni[a] = { x, y }; break end
          print("  " .. tostring(err))
        else print("  iki esya yazin, ornek: compass arrow") end
      end
    end
    -- thruster frekanslariyla cakisma kontrolu
    for a, f in pairs(yeni) do
      if f then
        for _, m in ipairs(M) do
          if f[1] == THRUSTER[m.duvar] and f[2] == TARAF[m.taraf] then
            print("UYARI: " .. PANEL_AD[a] .. " frekansi " .. ADLAR[m.duvar] .. " " .. ADLAR[m.taraf] .. " thruster linkiyle ayni!")
          end
        end
      end
    end
    cfg.panel = yeni; cfgYaz(cfg)
    PANEL = panelFrek()
    print("Kaydedildi."); print("")
  end
  hepsiniKapat()
  panelCanli()
  return
end

if args[1] == "esle" then
  local rl = relaylar()
  if #rl == 0 then
    print("Redstone Relay bulunamadi (wired modem + kablo ile bagli olmali).")
    return
  end
  print(#rl .. " relay bulundu. Her yuze sirayla 2 sn sinyal verilecek.")
  print("Hangi meme ufledigini yazin, ornek:  on alt")
  print("  (thruster duvari + memenin tarafi; hicbiri: bos Enter)")
  print("Duvar: on arka sol sag   Taraf: ust alt on arka sol sag")
  print("Enter ile basla"); read()
  local harita, bulunan = {}, 0
  for _, r in ipairs(rl) do
    for _, yuz in ipairs(redstone.getSides()) do
      for _, r2 in ipairs(rl) do for _, y2 in ipairs(redstone.getSides()) do
        pcall(peripheral.call, r2, "setAnalogOutput", y2, 0) end end
      local ok = pcall(peripheral.call, r, "setAnalogOutput", yuz, 15)
      if ok then
        -- bridge varsa link agindan okumayi dene
        local otomatik
        os.sleep(0.5)
        if bridge then
          for _, m in ipairs(M) do
            local ok2, v = pcall(bridge.getLinkSignal, THRUSTER[m.duvar], TARAF[m.taraf])
            if ok2 and type(v) == "number" and v > 0 then otomatik = m.duvar .. "/" .. m.taraf end
          end
        end
        while true do
          write(("%s %-6s -> %s"):format(r, yuz, otomatik and ("[" .. otomatik:gsub("/", " ") .. "] ") or ""))
          local c = read():lower()
          if c == "" and otomatik then c = otomatik:gsub("/", " ") end
          if c == "" then break end
          local d, t = c:match("^(%S+)%s+(%S+)$")
          local key = d and (d .. "/" .. t)
          local var = false
          for _, m in ipairs(M) do if key == m.duvar .. "/" .. m.taraf then var = true end end
          if var then
            if not harita[key] then bulunan = bulunan + 1 end
            harita[key] = { r, yuz }; break
          end
          print("  anlasilmadi; ornek: sol ust")
        end
      end
    end
  end
  for _, r2 in ipairs(rl) do for _, y2 in ipairs(redstone.getSides()) do
    pcall(peripheral.call, r2, "setAnalogOutput", y2, 0) end end
  cfg.harita = harita
  cfgYaz(cfg)
  print(""); print(bulunan .. " / " .. #M .. " link eslendi, kaydedildi.")
  for _, m in ipairs(M) do
    if not harita[m.duvar .. "/" .. m.taraf] then print("  eksik: " .. ADLAR[m.duvar] .. " " .. ADLAR[m.taraf]) end
  end
  return
end

local function sensorBul()
  local g = peripheral.find("gimbal_sensor")
  local a = peripheral.find("altitude_sensor")
  return g, a
end

if args[1] == "kur" then
  local g, a = sensorBul()
  print("Gimbal sensoru : " .. (g and peripheral.getName(g) or "YOK (denge kontrolu kapali)"))
  print("Irtifa sensoru : " .. (a and peripheral.getName(a) or "yok (GPS kullanilir)"))
  print("")
  print("Gemiyi monte ettiginiz (assemble) anda ON tarafi")
  print("hangi yone bakiyordu? (F3 ekraninda Facing)")
  while true do
    write("north/south/east/west [" .. (cfg.on or "north") .. "]: ")
    local c = read():lower()
    if c == "" then c = cfg.on or "north" end
    if FACING[c] then cfg.on = c; break end
  end
  cfgYaz(cfg)
  print("Kaydedildi.")
  return
end

if args[1] == "test" then
  hepsiniKapat()
  print("Her link 2 sn guc 8 ile calisir.")
  for _, m in ipairs(M) do
    print(("%-4s thruster, %-4s taraf"):format(ADLAR[m.duvar], ADLAR[m.taraf]))
    for _ = 1, 20 do yaz(m, 8, TAZELE > 0); os.sleep(0.1) end
    yaz(m, 0); os.sleep(0.5)
  end
  hepsiniKapat()
  print("Test bitti.")
  return
end

if args[1] == "sinyal" then
  assert(bridge, "redstone_link_bridge yok")
  -- Bridge'in davranisini olc: sinyal kalici mi, ayni anda birden fazla cift calisiyor mu?
  local function bul(d, t) for _, x in ipairs(M) do if x.duvar == d and x.taraf == t then return x end end end
  local m1, m2 = bul("on", "alt"), bul("arka", "alt")
  local a1, b1, a2, b2 = THRUSTER[m1.duvar], TARAF[m1.taraf], THRUSTER[m2.duvar], TARAF[m2.taraf]
  local function oku()
    local ok1, v1 = pcall(bridge.getLinkSignal, a1, b1)
    local ok2, v2 = pcall(bridge.getLinkSignal, a2, b2)
    local n = "?"
    if bridge.getActive then
      local ok, t = pcall(bridge.getActive)
      if ok and type(t) == "table" then n = #t end
    end
    return ("on=%s arka=%s aktif=%s"):format(ok1 and v1 or "?", ok2 and v2 or "?", n)
  end
  local function bekle(sn, tekrar)
    local basla = os.clock()
    while os.clock() - basla < sn do
      os.sleep(1)
      if tekrar then tekrar() end
      print("  " .. oku())
    end
  end
  print("3 deneme yapilacak, her biri 5 sn. Thruster'lara bakin.")
  print("Enter ile basla"); read()
  hepsiniKapat()

  print(""); print("1) ON thruster ALT memesi: BIR KEZ gonderildi")
  bridge.sendLinkSignal(a1, b1, 15)
  bekle(5)
  hepsiniKapat(); os.sleep(2)

  print(""); print("2) ON thruster ALT memesi: her 0.1 sn TEKRAR")
  local t0 = os.epoch("utc")
  bridge.sendLinkSignal(a1, b1, 15)
  print(("  bir gonderme %d ms surdu"):format(os.epoch("utc") - t0))
  local basla = os.clock()
  while os.clock() - basla < 5 do bridge.sendLinkSignal(a1, b1, 15); os.sleep(0.1) end
  hepsiniKapat(); os.sleep(2)

  print(""); print("3) ON ve ARKA ALT memeleri: ikisine AYNI ANDA, her 0.1 sn TEKRAR")
  basla = os.clock()
  while os.clock() - basla < 5 do
    parallel.waitForAll(function() bridge.sendLinkSignal(a1, b1, 15) end,
      function() bridge.sendLinkSignal(a2, b2, 15) end)
    os.sleep(0.1)
  end
  hepsiniKapat()

  print("")
  write("1'de 5 sn kesintisiz ufledi mi? (e/h) ")
  local c1 = read():lower() == "e"
  write("2'de kesintisiz ufledi mi? (e/h) ")
  local c2 = read():lower() == "e"
  write("3'te IKISI BIRDEN kesintisiz ufledi mi? (e/h) ")
  local c3 = read():lower() == "e"
  if c1 then cfg.tazele = 0 elseif c2 then cfg.tazele = 0.1 end
  cfgYaz(cfg)
  print("")
  if c1 then print("Sinyal kalici: bir kez gondermek yetiyor. Kaydedildi.")
  elseif c2 and c3 then print("Sinyal surekli tekrarlanacak. Kaydedildi, 'arac' ile surun.")
  elseif c2 then
    print("Tek cift tekrarla calisiyor ama iki cift birden calismiyor.")
    print("Redstone Relay kullanin: arac esle (README).")
  else print("Sinyal hic tutmuyor: Redstone Relay kullanin (arac esle).") end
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

---------------- sensorler ----------------
local gimbal, altS = sensorBul()
if gimbal and not cfg.on then
  print("Gimbal sensoru var ama on yon bilinmiyor: once 'arac kur'.")
  print("Denge kontrolu kapali. Devam icin Enter."); read()
  gimbal = nil
end
local F, R
if cfg.on then F = FACING[cfg.on]; R = { -F[3], 0, F[1] } end

-- Gemideki bilgisayarin kendi konumu uzak "plot" koordinatinda olabilir; sirayla
-- irtifa sensoru, CC: Sable, Astrocompass, GPS denenir.
local function yukseklikOku()
  if altS then
    local ok, h = pcall(altS.getHeight)
    if ok and type(h) == "number" then
      local ok2, v = pcall(altS.getVerticalSpeed)
      return h, "irtifa sensoru", ok2 and type(v) == "number" and v or nil
    end
  end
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

local K = { kaynak = "?" } -- y, t, vy
local function konumDongusu()
  while true do
    local y, src, vy = yukseklikOku()
    local t = os.clock()
    K.kaynak = src
    if y then
      if vy then K.vy = vy
      elseif K.y and t > K.t then
        local v = (y - K.y) / (t - K.t)
        K.vy = K.vy and (K.vy * 0.5 + v * 0.5) or v
      end
      K.y, K.t = y, t
    end
    os.sleep(0.05)
  end
end

-- Egim: burun yukari +, sag taraf asagi + (derece)
local A = {} -- pitch, roll, pr, rr (hizlar), t
local function egimDongusu()
  while true do
    local ok, g = pcall(gimbal.getGravity)
    local t = os.clock()
    if ok and type(g) == "table" then
      g = { g[1] or g.x, g[2] or g.y, g[3] or g.z }
      local gl = math.sqrt(dot(g, g))
      if gl > 1e-6 then
        local u = { -g[1] / gl, -g[2] / gl, -g[3] / gl }
        local p = math.deg(math.asin(clamp(dot(F, u), -1, 1)))
        local r = math.deg(math.asin(clamp(-dot(R, u), -1, 1)))
        if A.t and t > A.t then
          local dt = t - A.t
          A.pr = (A.pr or 0) * 0.5 + 0.5 * (p - A.pitch) / dt
          A.rr = (A.rr or 0) * 0.5 + 0.5 * (r - A.roll) / dt
        end
        A.pitch, A.roll, A.t = p, r, t
      end
    end
    os.sleep(0.05)
  end
end

---------------- surus ----------------
pcall(modemAc)
local yerel = yeniDurum()
local uzak, uzakId, uzakZaman = nil, nil, 0
local tut = { acik = false, durdu = false, hedef = nil, hover = cfg.hover or 0.3, olay = {},
  ip = 0, ir = 0, devrik = false, denge = true,
  dk = cfg.dk or 1, yk = cfg.yk or 1, -- canli ayar katsayilari
  gecmis = {} } -- son 3 sn: { t, pitch, roll, yukseklik hatasi }

-- tus degeri: true (klavye) ya da 0-1 (panel sinyal gucu)
local function deger(v)
  if v == true then return 1 elseif type(v) == "number" then return v end
  return 0
end

-- X / H / G / ayar olaylari (kaynak basina sayac; ilk goruste sadece kaydedilir)
local function olaylar(d, kaynak)
  if tut.olay[kaynak] == nil then tut.olay[kaynak] = d.olay or 0 end
  if d.olay and d.olay ~= tut.olay[kaynak] then
    tut.olay[kaynak] = d.olay
    if d.son == "x" then tut.acik = false; tut.durdu = true; hepsiniKapat()
    elseif d.son == "h" then
      tut.durdu, tut.devrik = false, false
      tut.ip, tut.ir = 0, 0
      if K.y then tut.acik = true; tut.hedef = K.y end
    elseif d.son == "g" then tut.denge = not tut.denge; tut.ip, tut.ir = 0, 0
    elseif d.son == "d-" then tut.dk = math.max(0.1, tut.dk * 0.7)
    elseif d.son == "d+" then tut.dk = math.min(5, tut.dk / 0.7)
    elseif d.son == "y-" then tut.yk = math.max(0.1, tut.yk * 0.7)
    elseif d.son == "y+" then tut.yk = math.min(5, tut.yk / 0.7)
    end
    cfg.dk, cfg.yk = tut.dk, tut.yk
  end
end

local function adim(d, dt)
  if tut.durdu then return 0 end

  -- denge
  local tx, ty = 0, 0
  local egimVar = gimbal and A.t and os.clock() - A.t < 1
  if egimVar and tut.denge then
    if math.abs(A.pitch) > DEVRILDI or math.abs(A.roll) > DEVRILDI then
      tut.devrik, tut.durdu, tut.acik = true, true, false
      hepsiniKapat(); return 0
    end
    local k = tut.dk
    tut.ir = clamp(tut.ir + DENGE_I * k * A.roll * dt, -0.3, 0.3)
    tut.ip = clamp(tut.ip + DENGE_I * k * A.pitch * dt, -0.3, 0.3)
    tx = k * (DENGE_P * A.roll + DENGE_D * (A.rr or 0)) + tut.ir
    ty = k * (DENGE_P * A.pitch + DENGE_D * (A.pr or 0)) + tut.ip
  end

  -- yukseklik
  local b = d.tus or {}
  local yon = deger(b.space) - deger(b.ctrl)
  local up
  if tut.acik then
    local yas = K.t and os.clock() - K.t or 99
    if yas < 1 then
      tut.hedef = tut.hedef + yon * YUKSELME_HIZI * dt
      local hata = tut.hedef - K.y
      tut.hover = clamp(tut.hover + KI * tut.yk * hata * dt, 0, 1)
      up = tut.hover + tut.yk * (KP * hata - KD * (K.vy or 0))
      tut.hata = hata
    elseif yas < 3 then up = tut.hover           -- konum kisa sure gelmedi: oldugu gibi
    else up = tut.hover - 0.15 end              -- uzun sure yok: yavasca alcal
  else
    up = yon * (d.guc or 9) / 9                  -- tutma kapali: elle
  end

  local now = os.clock()
  table.insert(tut.gecmis, { now, A.pitch or 0, A.roll or 0, tut.hata or 0 })
  while #tut.gecmis > 0 and now - tut.gecmis[1][1] > 3 do table.remove(tut.gecmis, 1) end

  local guc = (d.guc or 9) / 9
  local function ek(p, n) return deger(b[p]) - deger(b[n]) end
  uygula({ ek("w", "s") * guc, ek("d", "a") * guc, up, tx, ty, ek("e", "q") * guc })
  return up
end

-- Panel: basili frekanslar surus tusu olur (guc = sinyal/15), dur/tut/denge basildigi an
-- bir kez uygulanir. Klavye ile ayni durumu (yerel) kullanir, tuslari ayri tutar.
local panel = { tus = {}, var = false, zaman = 0 }
local function panelDongusu()
  local onceki = {}
  while true do
    local v = panelOku()
    local t, var = {}, false
    for a, g in pairs(v) do
      if g > 0 then var = true end
      if PANEL_TUS[a] and g > 0 then t[PANEL_TUS[a]] = PANEL_ANALOG and g / 15 or 1 end
      if PANEL_OLAY[a] and g > 0 and (onceki[a] or 0) == 0 then
        yerel.olay = yerel.olay + 1; yerel.son = PANEL_OLAY[a]
        if a == "dur" then yerel.tus = {} end
      end
    end
    onceki = v
    panel.tus, panel.var, panel.zaman = t, var, os.clock()
    os.sleep(0.05)
  end
end

local function satirlar(d, kaynak, up)
  local l = {}
  l[#l + 1] = "Guc: " .. d.guc .. "/9   Kontrol: " .. kaynak
  l[#l + 1] = ("Yukseklik: %s  (%s)"):format(K.y and ("%.1f"):format(K.y) or "?", K.kaynak)
  if tut.devrik then l[#l + 1] = "DEVRILDI: thruster'lar kapali (H ile devam)"
  elseif tut.durdu then l[#l + 1] = "ACIL DURDU: thruster'lar kapali (H ile devam)"
  elseif tut.acik then
    l[#l + 1] = ("Hedef: %.1f   Kaldirma: %d%%"):format(tut.hedef, math.floor(up * 100 + 0.5))
  else l[#l + 1] = "Yukseklik tutma KAPALI (H ile ac)" end
  if gimbal then
    l[#l + 1] = A.t and ("Burun %+.0f  Yatis %+.0f derece"):format(A.pitch, A.roll) or "Gimbal okunamiyor"
  else l[#l + 1] = "Denge kontrolu yok (gimbal sensoru?)" end
  -- son 3 sn'deki salinim: en buyuk egim ve yukseklik hatasi araligi
  local me, hmin, hmax = 0, 0, 0
  for _, g in ipairs(tut.gecmis) do
    me = math.max(me, math.abs(g[2]), math.abs(g[3]))
    hmin, hmax = math.min(hmin, g[4]), math.max(hmax, g[4])
  end
  l[#l + 1] = ("Salinim 3sn: egim %d derece, yukseklik %.1f blok"):format(math.floor(me + 0.5), hmax - hmin)
  l[#l + 1] = ("Denge %s x%.1f   Yukseklik x%.1f"):format(tut.denge and "ACIK" or "KAPALI", tut.dk, tut.yk)
  return l
end

local function kontrol()
  local onceki, sonDurum, sonCiz = "", 0, 0
  while true do
    if uzak and os.clock() - uzakZaman > 0.8 then uzak = nil end -- kumanda koptu: tuslar birakilir
    olaylar(yerel, "yerel")
    if uzak then olaylar(uzak, "kumanda") end
    if os.clock() - panel.zaman > 0.5 then panel.tus, panel.var = {}, false end -- okuma takildi
    local d, kaynak = uzak or yerel, uzak and "kumanda" or "klavye"
    if not uzak and next(panel.tus) then
      -- klavye + panel: ayni tus ikisinde de basiliysa buyugu
      local b = {}
      for k, v in pairs(yerel.tus) do b[k] = deger(v) end
      for k, v in pairs(panel.tus) do b[k] = math.max(b[k] or 0, v) end
      d, kaynak = { tus = b, guc = yerel.guc }, "panel"
    end
    local up = adim(d, 0.05)
    local l = satirlar(d, kaynak, up)
    local imza = table.concat(l, "|")
    if imza ~= onceki and os.clock() - sonCiz >= 0.25 then
      onceki, sonCiz = imza, os.clock()
      term.clear(); term.setCursorPos(1, 1)
      print("ARAC  (ID " .. os.getComputerID() .. ")" .. (cfg.ters and "" or "  [itis ters]")
    .. (KISISEL and "  [kisisel bridge]" or ""))
      print("")
      for _, s in ipairs(YARDIM) do print(s) end
      print("")
      for _, s in ipairs(l) do print(s) end
    end
    if uzakId and rednet.isOpen() and os.clock() - sonDurum > 0.3 then
      sonDurum = os.clock()
      rednet.send(uzakId, { satir = l }, PROTOKOL .. "_durum")
    end
    os.sleep(0.05)
  end
end

local function dinle()
  while true do
    local id, msg = rednet.receive(PROTOKOL)
    if type(msg) == "table" then
      if msg.dur then uzak = nil
      elseif msg.tus then uzak = msg; uzakId = id; uzakZaman = os.clock() end
    end
  end
end

local ok, err = pcall(function()
  hepsiniKapat()
  term.clear(); term.setCursorPos(1, 1); print("Konum bekleniyor...")
  local bitis = os.clock() + 5
  while os.clock() < bitis do
    local y, src, vy = yukseklikOku()
    if y then K.y, K.t, K.kaynak, K.vy = y, os.clock(), src, vy; break end
    os.sleep(0.2)
  end
  if K.y then tut.acik = true; tut.hedef = K.y + BASLANGIC_YUKSEKLIK
  else print("Konum alinamadi: yukseklik tutma kapali."); os.sleep(2) end

  gondericiVar = true
  if KISISEL then bridge.setWatchdog(1) end -- program donarsa 1 sn sonra thruster'lar kapanir
  local isler = { function() klavye(yerel) end, kontrol, konumDongusu, gonderici }
  if gimbal then isler[#isler + 1] = egimDongusu end
  if rednet.isOpen() then isler[#isler + 1] = dinle end
  if bridge and next(PANEL) then isler[#isler + 1] = panelDongusu end
  parallel.waitForAny(table.unpack(isler))
end)
hepsiniKapat()
cfg.hover = tut.hover; cfgYaz(cfg)
term.clear(); term.setCursorPos(1, 1)
print("Thruster'lar durduruldu.")
if not ok then printError(err) end
