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
--   arac sifirla    : ogrenilen agirlik merkezi duzeltmesini sil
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
  ileri = "Ileri (W)", geri = "Geri (S)", sol = "Sola don (A)", sag = "Saga don (D)",
  donSol = "Sola yat (Q)", donSag = "Saga yat (E)", yuksel = "Yuksel (Space)", alcal = "Alcal (Shift)",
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
local KP = 0.08                 -- hedefe uzaklik basina kaldirma
local KD = 0.08                 -- dikey hiz basina fren
local KI = 0.05                 -- havada kalma gucunu ogrenme hizi
-- Denge (gimbal sensoru): gemi yatinca ters tarafi kaldirir
local DENGE_P = 0.04            -- derece basina (25 derecede tam guc)
local DENGE_D = 0.02            -- derece/sn basina (yatma hizini frenler)
local DENGE_I = 0.02            -- surekli yatiksa (agirlik dengesiz) yavasca duzeltir
local DENGE_I_MAX = 0.8         -- agirlik merkezi duzeltmesinin siniri (donme gucunun orani)
local DENGE_I_HIZ = 8           -- yatma hizi bundan azken (derece/sn) duzeltme ogrenilir
local DENGE_KAT = 0.2           -- denge sertligi varsayilani (oyunda -/= ile degisir)
local DONUS_GUC = 0.22          -- A/D donus gucu carpani (donme hizi olculemezse)
local DONUS_FF = DONUS_GUC / 45 -- istenen donme hizi (derece/sn) basina on itis
-- Hiz modlari (1/2/3 tuslari). ileri: hedef ileri hiz (blok/sn, hiz sensoru varsa),
-- guc: sensorsuz itis, donus: en fazla donme hizi (derece/sn), donusIvme: donme hizinin
-- en hizli degisimi (derece/sn^2; dusuk = gemi frenleyebilecegi hizdan fazla donemez),
-- yukselme: Space/Ctrl ile hedef yukseklik degisimi (blok/sn)
local MODLAR = {
  { ad = "YAVAS",  ileri = 4,  guc = 0.35, donus = 25, donusIvme = 35, yukselme = 1 },
  { ad = "NORMAL", ileri = 12, guc = 0.7,  donus = 55, donusIvme = 60, yukselme = 2 },
  { ad = "HIZLI",  ileri = 40, guc = 1.0,  donus = 90, donusIvme = 90, yukselme = 4 },
}
local HIZ_K = 0.25              -- ileri hiz hatasi (blok/sn) basina itis
local DONUS_I = 0.01            -- donerken hedef hiza ulasamazsa itisi artirma hizi
local DONUS_FREN = 1.6          -- istenenden hizli donerken fren carpani
local DASH_SURE = 0.5           -- Ctrl iki kez: bu kadar sn kaldirma kesilir
local DASH_UCUS = 2.0           -- Space iki kez: yukari iten memeler bu kadar sn tam guc
local DASH_ESIK = 0.3           -- memenin itisinin en az bu kadari dunyaya gore yukari ise yakilir
local ROLL_DONUS = 30           -- Q/E birakilinca duzelme hizi (derece/sn)
local DASH_CIFT = 0.35          -- iki basis arasi en fazla bu kadar sn
local ROLL_HIZI = 20            -- Q/E basiliyken hedef yatis (roll) degisimi (derece/sn)
local ROLL_MAX = 45             -- hedef yatis en fazla bu kadar olabilir (derece)
local YON_P = 0.008             -- tus birakilinca yonu tutma: derece basina itis
local POZ_P = 0.08              -- tus birakilinca konumu tutma: blok basina itis
local POZ_D = 0.15              -- kayma hizi (blok/sn) basina fren
local POZ_MAX = 0.6             -- konum tutmanin kullanabilecegi en fazla itis
local YAN_TEST = 1.0            -- T testi: yana itis gucu (2.5 sn saga, 2.5 sn sola)
local YAN_SURE = 2.5
local YAN_I = 0.05              -- yana kaymayi ogrenme hizi (gemi duzken sabit kacak)
local YAN_G = 0.05              -- yatikken yana kacan kaldirmayi karsilama katsayisini ogrenme hizi
local DONUS_K = 0.01            -- donme hizi hatasi (derece/sn) basina itis
local CEVIRME = 30              -- bu dereceden fazla yatiksa "dogrulma" (integral durur)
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
        -- teget: on/arka thruster'in sol/sag memesi. Yana iterken on ve arka birlikte calisir;
        -- ikisinin agirlik merkezine uzakligi farkliysa gemiyi dondurur. Sadece donmek icin.
        local teget = (d == "on" or d == "arka") and (t == "sol" or t == "sag")
        m[#m + 1] = { duvar = d, taraf = t, teget = teget,
          etki = { f[1], f[2], f[3], tq[1], tq[2], tq[3] } }
      end
    end
  end
  return m
end

local AGIRLIK = { 1, 1, 1, 2, 2, 1 } -- yuvarlanma/yunuslama oncelikli

-- Istenen hareketi (6 eksen) 16 memeye dagit: 0 <= u <= 1, en kucuk kareler
local function dagit(M, hedef)
  local n = #M
  -- Onceki cozumden devam et (her tick biraz daha yaklasir; az islem)
  local u, L = M.u or {}, 0.4
  M.u = u
  for j = 1, n do
    u[j] = u[j] or 0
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
      local g = (M[j].teget and 0.4 or 0.01) * u[j] -- teget memeler pahali: sadece gerekince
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
    for _, m in ipairs(M) do
      -- ileri/yan/yukari tam guc: teget memeler olmadan (onlar sadece donme icin)
      if m.etki[i] > 0 and not (m.teget and i <= 3) then c[i] = c[i] + m.etki[i] end
    end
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
  "W/S ileri-geri  A/D sola-saga don  1/2/3 hiz modu",
  "Q/E yatis (roll; birakinca duzelir)",
  "Space/Ctrl iki kez: yukari/asagi dash",
  "T yan hiz sensoru testi",
  "Space / Ctrl(Shift) yuksel-alcal",
  "X acil dur  H burada tut",
  "P konum tutma ac/kapa",
  "G denge ac/kapa  -/= denge  [/] yukseklik",
  "Backspace cikis   (kontrol paneli: arac panel)",
}

-- Sadece tuslari dinler, d'yi gunceller. Ayri korutinde calisir: baska isler
-- (peripheral cagrilari) olay kacirsa bile tus birakma (key_up) kaybolmaz.
-- Canli ayar: - / = denge sertligi, [ / ] yukseklik sertligi
local AYAR_TUSU = { ["-"] = "d-", ["="] = "d+", ["+"] = "d+", ["["] = "y-", ["]"] = "y+" }

local function klavye(d)
  while true do
    local e, a, basili = os.pullEventRaw()
    if e == "terminate" or (e == "key" and a == keys.backspace) then return
    elseif e == "key" then
      -- X / H: sayac + komut (kumandadan gelen mesaj kaybolsa da bir kez uygulanir)
      if a == keys.x then d.tus = {}; d.olay = d.olay + 1; d.son = "x"
      elseif a == keys.h then d.olay = d.olay + 1; d.son = "h"
      elseif a == keys.g then d.olay = d.olay + 1; d.son = "g"
      elseif a == keys.p then d.olay = d.olay + 1; d.son = "p"
      elseif a == keys.r then d.olay = d.olay + 1; d.son = "r"
      elseif a == keys.t then d.olay = d.olay + 1; d.son = "t"
      elseif TUS[a] then
        local t_ = TUS[a]
        -- Space / Ctrl iki kez hizlica: dash (basili tutmanin tekrarlari sayilmaz)
        if (t_ == "space" or t_ == "ctrl") and not basili and not d.tus[t_] then
          local simdi = os.clock()
          d.sonBas = d.sonBas or {}
          if d.sonBas[t_] and simdi - d.sonBas[t_] < DASH_CIFT then
            d.olay = d.olay + 1; d.son = t_ == "space" and "dash+" or "dash-"; d.sonBas[t_] = nil
          else d.sonBas[t_] = simdi end
        end
        d.tus[t_] = true
      end
    elseif e == "key_up" and TUS[a] then d.tus[TUS[a]] = nil
    elseif e == "char" and (a == "1" or a == "2" or a == "3") then d.mod = tonumber(a)
    elseif e == "char" and AYAR_TUSU[a] then d.olay = d.olay + 1; d.son = AYAR_TUSU[a]
    end
  end
end
local function yeniDurum() return { tus = {}, mod = 2, olay = 0 } end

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
      print(""); print("Mod: " .. MODLAR[d.mod or 2].ad)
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

-- Dagitici olmadan dogrudan yaz: { ["on/alt"] = 15, ... } (yazilmayanlar 0)
local function dogrudanYaz(t)
  local yeni = {}
  for _, m in ipairs(M) do local k = m.duvar .. "/" .. m.taraf; yeni[k] = t[k] or 0 end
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

if args[1] == "sifirla" then
  cfg.trimP, cfg.trimR = nil, nil
  cfgYaz(cfg)
  print("Ogrenilen agirlik duzeltmesi silindi.")
  return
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

-- Hiz sensorleri (velocity_sensor): eksenine gore ileri ve yan olani bul.
-- donus: { ileri = {p, isaret}, yan = {p, isaret} } (bulunamayan nil)
local function hizSensorleri(F, R)
  local h, idx = {}, { x = 1, y = 2, z = 3 }
  if not F then return h end
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.getType(n) == "velocity_sensor" then
      local ok, ax = pcall(peripheral.call, n, "getAxis")
      local i = ok and idx[tostring(ax):lower()]
      if i and F[i] ~= 0 and not h.ileri then h.ileri = { peripheral.wrap(n), F[i] }
      elseif i and R[i] ~= 0 and not h.yan then h.yan = { peripheral.wrap(n), R[i] } end
    end
  end
  return h
end

if args[1] == "kur" then
  local g, a = sensorBul()
  print("Gimbal sensoru : " .. (g and peripheral.getName(g) or "YOK (denge kontrolu kapali)"))
  print("Irtifa sensoru : " .. (a and peripheral.getName(a) or "yok (GPS kullanilir)"))
  local hs = 0
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.getType(n) == "velocity_sensor" then hs = hs + 1 end
  end
  print("Hiz sensoru    : " .. hs .. " (konum tutma icin 2 tane: biri ileri, biri yana)")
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

-- Yatay konum (dunya x, z) ve geminin on tarafinin yonu. Yon sadece CC: Sable veya
-- navigation table ile bilinir; GPS irtifa sensoruyle tutmuyorsa (bilgisayar "plot"
-- koordinatindaysa) kullanilmaz.
local atan2 = math.atan2 or math.atan
local function wrap180(a) return (a + 180) % 360 - 180 end
local function quatParts(q)
  if type(q) ~= "table" then return nil end
  local v = rawget(q, "v")
  if type(v) == "table" and type(rawget(q, "a")) == "number" then return v.x, v.y, v.z, q.a end
  local x, y, z, w = rawget(q, "x"), rawget(q, "y"), rawget(q, "z"), rawget(q, "w")
  if type(x) == "number" and type(w) == "number" then return x, y, z, w end
  if type(q[1]) == "number" and type(q[4]) == "number" then return q[1], q[2], q[3], q[4] end
end
local function qrot(q, v)
  local x, y, z, w = quatParts(q)
  if not x then return nil end
  local tx, ty, tz = 2 * (y * v[3] - z * v[2]), 2 * (z * v[1] - x * v[3]), 2 * (x * v[2] - y * v[1])
  return { v[1] + w * tx + (y * tz - z * ty), v[2] + w * ty + (z * tx - x * tz), v[3] + w * tz + (x * ty - y * tx) }
end
local nav = peripheral.find("navigation_table")
local function yatayOku()
  local sl = rawget(_G, "sublevel")
  if type(sl) == "table" and sl.getLogicalPose then
    local ok, pose = pcall(sl.getLogicalPose)
    if ok and type(pose) == "table" and type(pose.position) == "table" and type(pose.position.x) == "number" then
      local okR, fw = pcall(qrot, pose.orientation, F)
      local hdg = okR and fw and math.deg(atan2(fw[1], fw[3])) or nil
      return pose.position.x, pose.position.z, hdg, "cc_sable"
    end
  end
  local hdg
  if nav then
    local ok, h = pcall(nav.getHeading)
    if ok and type(h) == "number" then hdg = wrap180(h + math.deg(atan2(F[1], F[3]))) end
  end
  local ac = rawget(_G, "astrocompass") or rawget(_G, "ac")
  if type(ac) == "table" and ac.getCoord then
    local ok, a, b, c = pcall(ac.getCoord)
    if ok and type(a) == "table" then a, c = a.x or a[1], a.z or a[3] end
    if ok and type(a) == "number" and type(c) == "number" then return a, c, hdg, "astrocompass" end
  end
  local x, y, z = gps.locate(0.3)
  if x and (not K.y or K.kaynak == "gps" or math.abs(y - K.y) < 8) then return x, z, hdg, "gps" end
  return nil, nil, hdg, nil
end

local Y = {} -- x, z, hdg (on tarafin yonu, derece), kaynak, t
local function yatayDongusu()
  local bos = 0
  while true do
    local x, z, hdg, src = yatayOku()
    if x then Y.x, Y.z, Y.hdg, Y.kaynak, Y.t = x, z, hdg, src, os.clock(); bos = 0
    else bos = bos + 1 end
    -- konum kaynagi hic yoksa bosuna GPS sorma
    os.sleep(bos > 20 and 2 or 0.05)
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
        local u = { -g[1] / gl, -g[2] / gl, -g[3] / gl } -- govdede "dunya yukari"
        -- gemi eksenlerinde: x ileri, y sag, z yukari
        local ux, uy, uz = dot(F, u), dot(R, u), u[2]
        local egim = math.deg(math.acos(clamp(uz, -1, 1))) -- 0 duz, 180 tam ters
        local h = math.sqrt(ux * ux + uy * uy)
        -- Yatma yonune gore burun/yatis; tam terste (yon belirsiz) yana dondur.
        -- Kucuk acilarda eskisiyle ayni: p ~ burun yukari, r ~ sag taraf asagi.
        local p, r
        if h < 0.02 then p, r = 0, egim
        else p, r = egim * ux / h, egim * -uy / h end
        A.u, A.egim = { ux, uy, uz }, egim
        if A.t and t > A.t then
          local dt = t - A.t
          -- tam tersten gecerken yon aniden degisebilir: hizi sinirla
          A.pr = (A.pr or 0) * 0.5 + 0.5 * clamp((p - A.pitch) / dt, -300, 300)
          A.rr = (A.rr or 0) * 0.5 + 0.5 * clamp((r - A.roll) / dt, -300, 300)
        end
        A.pitch, A.roll, A.t = p, r, t
        -- donme hizi (saga +): drone ile ayni hesap; isaret ucarken ogrenilir (cfg.donusIsaret)
        local okW, w = pcall(gimbal.getAngularRates)
        if okW and type(w) == "table" then
          w = { w[1] or w.x or 0, w[2] or w.y or 0, w[3] or w.z or 0 }
          A.donus = -dot(w, u) * (cfg.donusIsaret or 1)
        end
      end
    end
    os.sleep(0.05)
  end
end

-- Hiz sensorleri (gemiye gore ileri / sag, blok/sn) ve dunya konumundan hiz
local HS = hizSensorleri(F, R)
local H = {}
local function hizDongusu()
  local ox, oz, ot
  while true do
    -- cfg.hizTakas: T testi sensorlerin rollerini karisik bulduysa ileri/yan yer degistirir
    local si, sy = HS.ileri, HS.yan
    if cfg.hizTakas then si, sy = sy, si end
    if si then
      local ok, v = pcall(si[1].getVelocity)
      v = ok and type(v) == "number" and v * si[2] * (cfg.hizIleri or 1) or nil
      H.ileri = v and (H.ileri and H.ileri * 0.5 + v * 0.5 or v) or nil -- olcum titresimini yumusat
    end
    if sy then
      local ok, v = pcall(sy[1].getVelocity)
      v = ok and type(v) == "number" and v * sy[2] * (cfg.hizYan or 1) or nil
      H.yan = v and (H.yan and H.yan * 0.5 + v * 0.5 or v) or nil
    end
    if not (H.ileri and H.yan) then H.ileri, H.yan = nil, nil end
    if Y.t and Y.t ~= ot then
      if ot and Y.t > ot then
        local k = 1 / (Y.t - ot)
        Y.vx = (Y.vx or 0) * 0.5 + 0.5 * (Y.x - ox) * k
        Y.vz = (Y.vz or 0) * 0.5 + 0.5 * (Y.z - oz) * k
      end
      ox, oz, ot = Y.x, Y.z, Y.t
    end
    os.sleep(0.05)
  end
end

---------------- surus ----------------
pcall(modemAc)
local yerel = yeniDurum()
local uzak, uzakId, uzakZaman = nil, nil, 0
local tut = { acik = false, durdu = false, hedef = nil, hover = cfg.hover or 0.3, olay = {},
  -- ip/ir: agirlik merkezi ortada degilse gereken sabit duzeltme; ucarken ogrenilir,
  -- gemi duzgun ucarken kaydedilir, sonraki acilista bununla baslar
  ip = cfg.trimP or 0, ir = cfg.trimR or 0, denge = true,
  dk = cfg.dk or DENGE_KAT, yk = cfg.yk or 1, -- canli ayar katsayilari
  pozAcik = cfg.poz ~= false, yonInt = 0, iy = 0,
  yanG = cfg.yanG or 1, -- yatikken yana kacan kaldirmanin karsilanma katsayisi (ogrenilir)
  rollHedef = 0, -- Q/E ile ayarlanan hedef yatis (derece, sag taraf asagi +)
  donusHedef = 0, -- ivmesi sinirlanmis hedef donme hizi (derece/sn)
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
      tut.durdu = false
      tut.ip, tut.ir = cfg.trimP or 0, cfg.trimR or 0
      if K.y then tut.acik = true; tut.hedef = K.y end
    elseif d.son == "g" then tut.denge = not tut.denge; tut.ip, tut.ir = cfg.trimP or 0, cfg.trimR or 0
    elseif d.son == "r" then tut.rollSifirla = true
    elseif d.son == "dash+" or d.son == "dash-" then
      tut.dash = { yon = d.son == "dash+" and 1 or -1, t0 = os.clock() }
    elseif d.son == "t" then
      if H.yan then tut.test = { t0 = os.clock(), v0 = H.yan, i0 = H.ileri }; tut.testSonuc = nil
      else tut.testSonuc = "Test yapilamadi: yan hiz sensoru okunmuyor" end
    elseif d.son == "p" then tut.pozAcik = not tut.pozAcik; cfg.poz = tut.pozAcik; tut.kilit = nil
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

  -- Yukari dash: kontrol birakilir; once tam guc, sonra sadece havada tutan itis
  -- (dunyaya gore yukari). DASH_UCUS sn sonra kontrol geri gelir.
  if tut.dash and tut.dash.yon > 0 then
    local t = os.clock() - tut.dash.t0
    if t < DASH_UCUS then
      -- Her tick: gemi o an nasil durursa dursun, dunyaya gore yukari iten memeleri sec
      -- ve tam guc ver; digerleri kapali. Denge/donus/konum duzeltmesi yok.
      local u = (gimbal and A.t and os.clock() - A.t < 1 and A.u) or { 0, 0, 1 }
      local yak, adlar = {}, {}
      for _, m in ipairs(M) do
        if m.etki[1] * u[1] + m.etki[2] * u[2] + m.etki[3] * u[3] > DASH_ESIK then
          local k = m.duvar .. "/" .. m.taraf
          yak[k] = 15; adlar[#adlar + 1] = k
        end
      end
      table.sort(adlar)
      tut.dash.memeler = table.concat(adlar, " ")
      tut.kilit, tut.birak, tut.yonHedef, tut.donusHedef, tut.dI = nil, nil, nil, 0, 0
      dogrudanYaz(yak)
      return 1
    end
    -- kontrol geri: durabilecegi yukseklige hedef koy
    if K.y then tut.hedef = math.max(K.y + (K.vy or 0) * 0.5, (tut.taban or -1e9) + 1) end
    tut.dash = nil
  end

  -- denge
  local tx, ty = 0, 0
  local egimVar = gimbal and A.t and os.clock() - A.t < 1
  -- Q/E: hedef yatisi degistir (birakilinca o degerde kalir)
  local tus0 = d.tus or {}
  local qeRoll = deger(tus0.e) - deger(tus0.q)
  -- Q/E birakilinca kendiliginden duzel (R de ayni)
  tut.rollSifirla = qeRoll == 0
  if tut.rollSifirla then
    local adimR = ROLL_DONUS * dt
    tut.rollHedef = math.abs(tut.rollHedef) <= adimR and 0 or tut.rollHedef - adimR * (tut.rollHedef > 0 and 1 or -1)
    if tut.rollHedef == 0 then tut.rollSifirla = false end
  end
  tut.rollHedef = clamp(tut.rollHedef + qeRoll * ROLL_HIZI * dt, -ROLL_MAX, ROLL_MAX)
  -- istenen yatis disindaki egim (devrilme/dogrulma karari icin)
  local fazlaEgim = (A.egim or 0) - math.abs(tut.rollHedef)
  local rollHata = (A.roll or 0) - tut.rollHedef
  if egimVar and tut.denge then
    local k = tut.dk
    if fazlaEgim < CEVIRME then
      -- Agirlik merkezi duzeltmesi sadece gemi SABIT yatikken ogrenilir (yatma hizi dusuk):
      -- sallanirken ogrenirse duzeltme salinimi buyutur (besik gibi sallanma).
      local ki = DENGE_I * k
      if math.abs(A.rr or 0) < DENGE_I_HIZ then
        tut.ir = clamp(tut.ir + ki * rollHata * dt, -DENGE_I_MAX, DENGE_I_MAX)
      end
      if math.abs(A.pr or 0) < DENGE_I_HIZ then
        tut.ip = clamp(tut.ip + ki * A.pitch * dt, -DENGE_I_MAX, DENGE_I_MAX)
      end
      -- 2 sn kesintisiz duz ve sakin ucarken ogrenilen duzeltme "iyi" (cikista kaydedilir)
      if tut.havada and tut.rollHedef == 0 and A.egim < 5
        and math.abs(A.pr or 0) < 5 and math.abs(A.rr or 0) < 5 then
        tut.sakin = (tut.sakin or 0) + dt
        if tut.sakin > 2 then tut.iyiTrim = { tut.ip, tut.ir } end
      else tut.sakin = 0 end
    end
    tx = k * (DENGE_P * rollHata + DENGE_D * (A.rr or 0)) + tut.ir
    ty = k * (DENGE_P * A.pitch + DENGE_D * (A.pr or 0)) + tut.ip
  end

  -- yukseklik
  local b = d.tus or {}
  local MOD = MODLAR[d.mod or 2] or MODLAR[2]
  local yon = deger(b.space) - deger(b.ctrl)
  local up
  -- asagi dash yere (baslangic yuksekligine) 4 bloktan fazla yaklasinca erken biter
  local yereYakin = tut.dash and tut.dash.yon < 0 and K.y and tut.taban and K.y < tut.taban + 4
  if tut.dash and os.clock() - tut.dash.t0 < DASH_SURE and not yereYakin then
    -- dash: kisa sure tam guc yukari; asagi icin kaldirma kesilir (gemi duser)
    up = tut.dash.yon > 0 and 1 or 0
  elseif tut.dash then
    -- dash bitti: gemi hizlanmis durumda; durabilecegi yukseklige hedefi koy (yerin ustunde)
    if K.y then
      local vy = K.vy or 0
      tut.hedef = K.y + vy * 0.5
      if tut.taban then tut.hedef = math.max(tut.hedef, tut.taban + 1) end
    end
    tut.dash = nil
    up = tut.hover
  elseif tut.acik then
    local yas = K.t and os.clock() - K.t or 99
    if yas < 1 then
      tut.hedef = tut.hedef + yon * MOD.yukselme * dt
      if tut.taban then tut.hedef = math.max(tut.hedef, tut.taban + 1) end
      local hata = tut.hedef - K.y
      tut.hover = clamp(tut.hover + KI * tut.yk * hata * dt, 0, 1)
      up = tut.hover + tut.yk * (KP * hata - KD * (K.vy or 0))
      tut.hata = hata
      if math.abs(hata) < 1 then tut.havada = true end -- hedef yukseklige ilk kez ulasti
    elseif yas < 3 then up = tut.hover           -- konum kisa sure gelmedi: oldugu gibi
    else up = tut.hover - 0.15 end              -- uzun sure yok: yavasca alcal
  else
    up = yon * MOD.guc                           -- tutma kapali: elle
  end

  local now = os.clock()
  table.insert(tut.gecmis, { now, A.pitch or 0, A.roll or 0, tut.hata or 0 })
  while #tut.gecmis > 0 and now - tut.gecmis[1][1] > 3 do table.remove(tut.gecmis, 1) end

  local guc = MOD.guc
  local function ek(p, n) return deger(b[p]) - deger(b[n]) end
  -- serbest yatis: yatikken yana duzeltme yok, gemi yattigi tarafa kayar
  local serbestAktif = math.abs(tut.rollHedef) > 0.5 -- yatis her zaman serbest
  -- Kaldirma kuvveti gemiye gore degil dunyaya gore "yukari": yatik/ters gemide de
  -- yuksekligini korur. (Duz gemide eskisiyle ayni.)
  local fx, fy, fz = 0, 0, up
  if egimVar and A.u then
    local kuvvet = up * CAP[3]
    fx, fy, fz = kuvvet * A.u[1] / CAP[1], kuvvet * A.u[2] / CAP[2], kuvvet * A.u[3] / CAP[3]
    if serbestAktif then
      -- yana bileseni birak; kalan itisi dikey payi ayni kalacak sekilde buyut
      local k = kuvvet / math.max(A.u[1] ^ 2 + A.u[3] ^ 2, 0.25)
      fx, fy, fz = k * A.u[1] / CAP[1], 0, k * A.u[3] / CAP[3]
    end
  end
  -- Donme: A/D acik kontrol + donme hizi olculebiliyorsa istenen hizi tut
  -- (A/D basili degilken donmeyi frenler).
  local qe = ek("d", "a")
  local tz = qe * guc * DONUS_GUC
  local duz = fazlaEgim < CEVIRME
  -- hedef donme hizi birden degil, modun ivmesiyle degisir: gemi frenleyebilecegi
  -- hizdan fazla donmez, birakinca da topac gibi donmeye devam etmez
  local istenen = qe * MOD.donus
  local adimD = MOD.donusIvme * dt
  tut.donusHedef = tut.donusHedef + clamp(istenen - tut.donusHedef, -adimD, adimD)
  if egimVar and A.donus and duz then
    local hedefHiz = tut.donusHedef
    -- istenenden hizli donuyorsa (fren) daha sert: topac gibi donmeye devam etmesin
    local hataD = hedefHiz - A.donus
    -- donerken hedef hiza ulasamiyorsa itisi yavasca artir; birakinca sifirla
    if qe ~= 0 and math.abs(hedefHiz) > 5 then
      tut.dI = clamp((tut.dI or 0) + DONUS_I * hataD * dt, -0.6, 0.6)
    else tut.dI = 0 end
    tz = DONUS_FF * hedefHiz + tut.dI + DONUS_K * hataD * (hataD * A.donus < 0 and DONUS_FREN or 1)
    -- Q/E birakilip donme durunca o yonu kaydet ve tut
    tut.yonInt = tut.yonInt + A.donus * dt
    if qe ~= 0 or not tut.pozAcik or math.abs(tut.donusHedef) > 1 then tut.yonHedef = nil
    elseif not tut.yonHedef and math.abs(A.donus) < 5 then tut.yonHedef = tut.yonInt end
    if tut.yonHedef then tz = tz + clamp(YON_P * (tut.yonHedef - tut.yonInt), -0.3, 0.3) end
    -- isaret kontrolu: Q/E basiliyken olculen donus, istenenin tersiyse isaret yanlistir
    -- Q/E basili degilken donme frenlendigi halde hizlaniyorsa isaret yanlistir
    if qe == 0 then
      local a = math.abs(A.donus)
      if a > 30 and a > (tut.oncekiDonus or 0) + 0.3 and a > math.abs(tut.donusHedef) + 20 then
        tut.kacak = (tut.kacak or 0) + dt
      else tut.kacak = math.max(0, (tut.kacak or 0) - dt) end
      tut.oncekiDonus = a
      if tut.kacak > 0.5 then
        cfg.donusIsaret = -(cfg.donusIsaret or 1); tut.kacak = 0; tut.yonHedef = nil; cfgYaz(cfg)
      end
    end
    if math.abs(tut.donusHedef) > 5 and math.abs(A.donus) > 5 then
      tut.isaretKanit = (tut.isaretKanit or 0) + (A.donus * tut.donusHedef > 0 and dt or -dt)
      if tut.isaretKanit < -1.5 then
        cfg.donusIsaret = -(cfg.donusIsaret or 1); tut.isaretKanit = 0; cfgYaz(cfg)
        tut.yonHedef = nil
      elseif tut.isaretKanit > 3 then tut.isaretKanit = 3 end
    end
  end
  -- Konum tutma: W/A/S/D birakilinca once fren, yavaslayinca o noktayi kaydedip tut.
  local px, py = 0, 0
  local hareket = b.w or b.s
  -- Hiz sensoru isareti: W/A/S/D basiliyken olculen hiz basilan yonun tersiyse cevir
  local function isaretOgren(ad, istek, v)
    if istek == 0 or not v or math.abs(v) < 1 then return end
    local k = "kanit_" .. ad
    tut[k] = clamp((tut[k] or 0) + (v * istek > 0 and dt or -dt), -1, 2)
    if tut[k] <= -1 then cfg[ad] = -(cfg[ad] or 1); tut[k] = 0; tut.kilit = nil; cfgYaz(cfg) end
  end
  isaretOgren("hizIleri", ek("w", "s"), H.ileri)
  -- Konum tutma ancak gemi kalkip hedef yukseklige ulasinca baslar (yerdeyken kaldirmayi yemesin)
  local havada = tut.havada or not tut.acik
  if hareket or not tut.pozAcik or not duz or not havada or serbestAktif then
    tut.kilit, tut.birak = nil, nil
    -- serbest yatista: sadece ileri-geri kaymayi frenle (yana serbest)
    if serbestAktif and not hareket and H.ileri and havada then
      px = clamp(-POZ_D * H.ileri, -POZ_MAX, POZ_MAX)
    end
  else
    local now2 = os.clock()
    tut.birak = tut.birak or now2
    -- hiz (gemiye gore: ileri, sag) ve kaydedilen noktaya gore konum hatasi
    local vx, vy = H.ileri, H.yan
    local ex, ey
    local yatayVar = Y.t and now2 - Y.t < 1 and Y.hdg
    local s_, c_
    if yatayVar then s_, c_ = math.sin(math.rad(Y.hdg)), math.cos(math.rad(Y.hdg)) end
    if not vx and yatayVar and Y.vx then
      vx, vy = Y.vx * s_ + Y.vz * c_, -Y.vx * c_ + Y.vz * s_
    end
    if vx then
      local hiz = math.sqrt(vx * vx + vy * vy)
      if not tut.kilit and (hiz < 0.7 or now2 - tut.birak > 2) then
        tut.kilit = { x = yatayVar and Y.x, z = yatayVar and Y.z, dx = 0, dy = 0 }
      end
      if tut.kilit then
        local k = tut.kilit
        if k.x and yatayVar then
          local dx, dz = k.x - Y.x, k.z - Y.z
          ex, ey = dx * s_ + dz * c_, -dx * c_ + dz * s_
        else
          -- dunya konumu yok: hiz sensorleriyle tahmin (gemi donerse vektor de doner)
          k.dx, k.dy = k.dx + vx * dt, k.dy + vy * dt
          local th = math.rad((A.donus or 0) * dt)
          k.dx, k.dy = k.dx * math.cos(th) + k.dy * math.sin(th), -k.dx * math.sin(th) + k.dy * math.cos(th)
          ex, ey = -k.dx, -k.dy
        end
        tut.sapma = math.sqrt(ex * ex + ey * ey)
      end
      px = clamp(POZ_P * (ex or 0) - POZ_D * vx, -POZ_MAX, POZ_MAX)
      py = clamp(POZ_P * (ey or 0) - POZ_D * vy, -POZ_MAX, POZ_MAX)
      -- isaret ters ise: fren uygulandigi halde hiz artar -> o ekseni cevir
      if H.ileri then
        for _, e in ipairs({ { "hizIleri", vx, px } }) do
          local ad, v, f = e[1], e[2], e[3]
          local a = math.abs(v)
          local k = "kacak_" .. ad
          if a > 1.5 and a > (tut["once_" .. ad] or 0) and f * v < 0 then tut[k] = (tut[k] or 0) + dt
          else tut[k] = math.max(0, (tut[k] or 0) - dt) end
          tut["once_" .. ad] = a
          if tut[k] > 0.7 then cfg[ad] = -(cfg[ad] or 1); tut[k] = 0; tut.kilit = nil; cfgYaz(cfg) end
        end
      end
    end
  end
  -- Yana gitme tusu yok: yan hiz her zaman sifira cekilir. Yatikken yana kacan itis
  -- (ornek: gemi tam ortadan kaldirilmiyorsa) zamanla ogrenilip karsilanir.
  if tut.test then
    -- T testi: once saga, sonra sola it; sensorun tepkisini olc
    local T, t = tut.test, os.clock() - tut.test.t0
    tut.kilit = nil
    if not H.yan then tut.test = nil; tut.testSonuc = "Test yarida kaldi: yan sensor okunmuyor"
    elseif t < YAN_SURE then py = YAN_TEST; T.yon = "SAGA"
    elseif t < 2 * YAN_SURE then T.v1 = T.v1 or H.yan; T.i1 = T.i1 or H.ileri; py = -YAN_TEST; T.yon = "SOLA"
    elseif t < 2 * YAN_SURE + 0.2 then T.v2 = T.v2 or H.yan; T.i2 = T.i2 or H.ileri; py = 0
    else
      -- saga itiste hiz artmali, sola itiste azalmali: (d1 - d2) / 2 tepkiyi verir
      local ty_ = ((T.v1 - T.v0) - (T.v2 - T.v1)) / 2
      local ti_ = ((T.i1 - T.i0) - (T.i2 - T.i1)) / 2
      local sayi = ("(yan sensor %+.2f, ileri sensor %+.2f)"):format(ty_, ti_)
      tut.test = nil
      tut.iy, tut.yanKanit, tut.yanSay, tut.yanKapali = 0, 0, nil, false
      if math.abs(ty_) >= 0.15 and math.abs(ty_) >= math.abs(ti_) then
        if ty_ < 0 then cfg.hizYan = -(cfg.hizYan or 1) end
        cfg.yanTestli = true; cfgYaz(cfg)
        tut.testSonuc = (ty_ > 0 and "Test: DOGRU " or "Test: yan sensor TERSTI, cevrildi ") .. sayi
      elseif math.abs(ti_) >= 0.15 then
        -- yana ittik ama "ileri" sensor tepki verdi: roller karisik, yer degistir
        cfg.hizYan = (ti_ > 0 and 1 or -1) * (cfg.hizIleri or 1)
        cfg.hizIleri = 1 -- ileri isareti W ile yeniden ogrenilir
        cfg.hizTakas = not cfg.hizTakas; cfg.yanTestli = true; cfgYaz(cfg)
        tut.testSonuc = "Test: sensorler KARISIKTI, yer degistirildi " .. sayi
      else
        tut.testSonuc = "Test: hic tepki yok, gemi yana gitmedi mi? " .. sayi
      end
    end
  elseif H.yan and duz and havada and not tut.yanKapali and not serbestAktif and tut.pozAcik then
    if not tut.kilit then py = clamp(-POZ_D * H.yan, -POZ_MAX, POZ_MAX) end
    -- Yatikken kaldirmanin yana kacan kismi egimle buyur: sabit ek itis yerine karsilama
    -- katsayisini (yanG) ogren; boylece bir acida ogrenilen her acida ise yarar.
    -- Gemi duzken kalan kucuk kacak icin sabit ek itis (iy).
    -- (yana itis zaten tamamen doluyken ogrenme durur: yoksa katsayi sacmalar)
    if math.abs(tut.sonYan or 0) > 1 then
    elseif math.abs(fy) > 0.05 then
      tut.yanG = clamp(tut.yanG - YAN_G * H.yan * (fy > 0 and 1 or -1) * dt, 0.3, 5)
    else
      tut.iy = clamp((tut.iy or 0) - YAN_I * H.yan * dt, -0.3, 0.3)
    end
    py = py + (tut.iy or 0) + fy * (tut.yanG - 1)
    -- Yan sensor isareti: 0.5 sn'lik pencerelerde itisteki degisim ile olculen ivmedeki
    -- degisim ayni yonde olmali (sabit bozucu kuvvet farkta yok olur). Ters yondeyse isaret
    -- terstir: cevirip /arac.cfg'ye kaydet. 3 kez cevirip yine tutmazsa yan duzeltmeyi kapat.
    local w = tut.yanPen or { t = os.clock(), v = H.yan, p = 0, n = 0 }
    tut.yanPen = w
    w.p, w.n = w.p + py, w.n + 1
    local simdi = os.clock()
    if simdi - w.t >= 0.5 then
      local P, acc = w.p / w.n, (H.yan - w.v) / (simdi - w.t)
      local o, cevrildi = tut.yanOnceki, false
      if o and not cfg.yanTestli and simdi - (tut.yanCevir or -99) > 2 then
        local dP, dA = P - o.P, acc - o.acc
        local kanit = 0
        if math.abs(dP) > 0.08 and math.abs(dA) > 0.5 then kanit = dP * dA > 0 and 1 or -1 end
        -- tam gucle karsi itiyoruz ama olculen hiz ayni yonde buyuyor: isaret ters
        if math.abs(P) > 0.5 and P * H.yan < 0 and math.abs(H.yan) > math.abs(w.v) + 0.5 then kanit = -1 end
        if kanit ~= 0 then
          tut.yanKanit = clamp((tut.yanKanit or 0) + kanit, -4, 4)
          if tut.yanKanit <= -4 then
            cfg.hizYan = -(cfg.hizYan or 1); cfgYaz(cfg)
            tut.iy, tut.yanKanit, tut.kilit, cevrildi, tut.yanCevir = 0, 0, nil, true, simdi
            tut.yanSay = (tut.yanSay or 0) + 1
            if tut.yanSay >= 3 then tut.yanKapali = true end
          end
        end
      end
      tut.yanOnceki = (not cevrildi) and { P = P, acc = acc } or nil
      tut.yanPen = { t = simdi, v = H.yan, p = 0, n = 0 }
    end
  end
  -- Yana itis tamamen dolduysa gemi bu yatisi tasiyamiyor: yatisi yavasca geri al
  local yanToplam = fy + py
  tut.sonYan = yanToplam
  -- (sadece gemi yana hizlanmaya devam ederken; yavaslamaya basladiysa bu aci tasinabiliyor)
  local vyA = math.abs(H.yan or 0)
  tut.yanIvme = (tut.yanIvme or 0) * 0.9 + 0.1 * (vyA - (tut.vyOnce or vyA)) / dt
  tut.vyOnce = vyA
  if not serbestAktif and math.abs(yanToplam) > 0.95 and tut.rollHedef ~= 0 and yanToplam * (H.yan or 0) < 0
    and vyA > 0.5 and tut.yanIvme > 0.05 then
    tut.yanDolu = (tut.yanDolu or 0) + dt
  else tut.yanDolu = math.max(0, (tut.yanDolu or 0) - 2 * dt) end
  if tut.yanDolu > 1 then
    local geri = 2 * dt
    tut.rollHedef = math.abs(tut.rollHedef) <= geri and 0 or tut.rollHedef - geri * (tut.rollHedef > 0 and 1 or -1)
    tut.yatisSinir = math.abs(tut.rollHedef)
  end
  -- Ileri: hiz sensoru varsa modun hizina kadar hizlan (birakinca konum tutma frenler),
  -- yoksa modun gucuyle it
  local ileri = ek("w", "s") * guc
  if H.ileri and ek("w", "s") ~= 0 then
    local hedefV = ek("w", "s") * MOD.ileri * (ek("w", "s") < 0 and 0.6 or 1)
    ileri = clamp(HIZ_K * (hedefV - H.ileri), -1, 1)
  end
  -- konum/yan duzeltme komutlari ani sicramasin (sallanmayi azaltir): tick basina en fazla 0.08
  tut.pxS = (tut.pxS or 0) + clamp(px - (tut.pxS or 0), -0.08, 0.08)
  local pyD = yanToplam - fy
  tut.pyS = (tut.pyS or 0) + clamp(pyD - (tut.pyS or 0), -0.08, 0.08)
  uygula({ ileri + fx + tut.pxS, fy + tut.pyS, fz, tx, ty, clamp(tz, -1, 1) })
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
  local MOD = MODLAR[d.mod or 2] or MODLAR[2]
  l[#l + 1] = "Mod: " .. MOD.ad .. "   Kontrol: " .. kaynak
    .. (tut.dash and (tut.dash.yon > 0 and "   DASH YUKARI" or "   DASH ASAGI") or "")
  if tut.dash and tut.dash.memeler then l[#l + 1] = "Dash memeleri: " .. tut.dash.memeler end
  l[#l + 1] = ("Yukseklik: %s  (%s)"):format(K.y and ("%.1f"):format(K.y) or "?", K.kaynak)
  if tut.durdu then l[#l + 1] = "ACIL DURDU: thruster'lar kapali (H ile devam)"
  elseif tut.acik then
    l[#l + 1] = ("Hedef: %.1f   Kaldirma: %d%%"):format(tut.hedef, math.floor(up * 100 + 0.5))
  else l[#l + 1] = "Yukseklik tutma KAPALI (H ile ac)" end
  if gimbal then
    l[#l + 1] = A.t and ("Egim %d  Burun %+.0f  Yatis %+.0f"):format(math.floor(A.egim + 0.5), A.pitch, A.roll)
      .. ((A.egim or 0) > 90 and "  TERS: donuyor" or "")
      .. (tut.rollHedef ~= 0 and ("  Hedef yatis %+.0f"):format(tut.rollHedef) or "")
      .. ((tut.yanDolu or 0) > 1 and "  (yana itis yetmiyor, yatis azaltiliyor)" or "")
      .. (A.donus and ("  Donus %+.0f/sn"):format(A.donus) or "") or "Gimbal okunamiyor"
  else l[#l + 1] = "Denge kontrolu yok (gimbal sensoru?)" end
  -- son 3 sn'deki salinim: en buyuk egim ve yukseklik hatasi araligi
  local me, hmin, hmax = 0, 0, 0
  for _, g in ipairs(tut.gecmis) do
    me = math.max(me, math.abs(g[2]), math.abs(g[3]))
    hmin, hmax = math.min(hmin, g[4]), math.max(hmax, g[4])
  end
  l[#l + 1] = ("Salinim 3sn: egim %d derece, yukseklik %.1f blok"):format(math.floor(me + 0.5), hmax - hmin)
  l[#l + 1] = ("Denge %s x%.1f   Yukseklik x%.1f"):format(tut.denge and "ACIK" or "KAPALI", tut.dk, tut.yk)
  if gimbal then
    local sinir = math.max(math.abs(tut.ip), math.abs(tut.ir)) > DENGE_I_MAX * 0.95
    l[#l + 1] = ("Agirlik duzeltme: burun %+.2f yatis %+.2f"):format(tut.ip, tut.ir)
      .. (sinir and "  SINIRDA!" or "")
  end
  local kaynakP = H.ileri and "hiz sensoru" or (Y.t and Y.hdg and Y.kaynak) or nil
  if H.ileri then l[#l + 1] = ("Hiz: ileri %+.1f  sag %+.1f blok/sn  yan duzeltme x%.2f %+.2f"):format(H.ileri, H.yan, tut.yanG, tut.iy or 0)
    .. (tut.yanSay and (" (isaret %d kez cevrildi)"):format(tut.yanSay) or "") end
  if tut.test then
    l[#l + 1] = "TEST: simdi " .. (tut.test.yon or "") .. " itiliyor. Calismasi gereken memeler:"
    local m = {}
    for k, v in pairs(ISTENEN or {}) do
      if v > 0 and (k:sub(1, 4) == "sol/" or k:sub(1, 4) == "sag/") then m[#m + 1] = k .. "=" .. v end
    end
    table.sort(m)
    l[#l + 1] = "  " .. table.concat(m, " ")
  elseif tut.testSonuc then l[#l + 1] = tut.testSonuc end
  if tut.yanKapali then l[#l + 1] = "YAN DUZELTME KAPALI: sensor tutarsiz (T ile test et)" end
  if not tut.pozAcik then l[#l + 1] = "Konum tutma KAPALI (P)"
  elseif not kaynakP then l[#l + 1] = "Konum tutma: hiz sensoru / CC: Sable yok"
  elseif tut.acik and not tut.havada then l[#l + 1] = "Konum tutma: kalkis bekleniyor"
  elseif tut.kilit then l[#l + 1] = ("Konum tutuluyor (%s): sapma %.1f blok"):format(kaynakP, tut.sapma or 0)
  elseif tut.birak then l[#l + 1] = "Konum tutma: duruyor..."
  else l[#l + 1] = "Konum tutma hazir (" .. kaynakP .. ")" end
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
      d, kaynak = { tus = b, mod = yerel.mod }, "panel"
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
  if K.y then tut.acik = true; tut.taban = K.y; tut.hedef = K.y + BASLANGIC_YUKSEKLIK
  else print("Konum alinamadi: yukseklik tutma kapali."); os.sleep(2) end

  gondericiVar = true
  if KISISEL then bridge.setWatchdog(1) end -- program donarsa 1 sn sonra thruster'lar kapanir
  local isler = { function() klavye(yerel) end, kontrol, konumDongusu, gonderici }
  if gimbal then isler[#isler + 1] = egimDongusu end
  if F then isler[#isler + 1] = yatayDongusu; isler[#isler + 1] = hizDongusu end
  if rednet.isOpen() then isler[#isler + 1] = dinle end
  if bridge and next(PANEL) then isler[#isler + 1] = panelDongusu end
  parallel.waitForAny(table.unpack(isler))
end)
hepsiniKapat()
cfg.hover = tut.hover; cfg.yanG = tut.yanG
if tut.iyiTrim then cfg.trimP, cfg.trimR = tut.iyiTrim[1], tut.iyiTrim[2] end
cfgYaz(cfg)
term.clear(); term.setCursorPos(1, 1)
print("Thruster'lar durduruldu.")
if not ok then printError(err) end
