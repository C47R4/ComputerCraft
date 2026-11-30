-- Aerofleet ortak ayarlari.
-- Degistirmek icin /aerofleet/local.lua olusturup degistirmek istediginiz alanlari donduren
-- bir tablo yazin:   return { tick = 0.1, flight = { cruiseY = 140 } }
local cfg = {
  protocol = "aerofleet",
  serverHost = "aerofleet-server",
  heartbeat = 2,            -- cihaz durum bildirimi (sn)
  offlineAfter = 10,        -- (sn) bu kadar sessiz kalan arac cevrimdisi sayilir
  tick = 0.2,               -- ucus kontrol dongusu (sn)

  flight = {
    cruiseY = 120,          -- duraklar arasi seyir yuksekligi (nil = dogrudan git)
    cruiseMinDist = 24,     -- bundan yakin hedeflere seyir yuksekligine cikmadan gidilir
    arriveDist = 1.5,       -- yatay varis toleransi (blok)
    arriveY = 1.0,          -- dikey varis toleransi
    arriveSpeed = 0.6,      -- varista hiz bunun altinda olmali (blok/sn)
    settleTime = 1.0,       -- (sn) tolerans icinde bu kadar kalinca varilmis sayilir
    maxSpeed = 12,          -- istenen en yuksek yatay hiz (blok/sn)
    maxClimb = 4,           -- istenen en yuksek dikey hiz
    slowDist = 20,          -- hedefe bu mesafeden itibaren yavasla
    alignAngle = 35,        -- bu acidan fazla yon hatasinda ileri itki verilmez (derece)
    -- PID kazanclari (hiz hatasi -> kanal komutu)
    kThrust = 0.25, kLift = 0.35, kYaw = 0.02, kYawD = 0.01, kStrafe = 0.25,
    hoverLift = 0.0,        -- hava gemisi askida kalmak icin gereken sabit lift komutu
    stuckTime = 15,         -- (sn) bu kadar ilerleme olmazsa "sikisti" hatasi
    timeout = 900,          -- (sn) tek bir ucus bacagi icin en fazla sure
  },

  fuelLow = 0.2,            -- yakit bu oranin altina inerse yakit duragina gidilir
  fuelFull = 0.95,

  saveDir = "/aerofleet/data",
}

local function merge(dst, src)
  for k, v in pairs(src) do
    if type(v) == "table" and type(dst[k]) == "table" then merge(dst[k], v) else dst[k] = v end
  end
end
cfg.merge = merge

if fs and fs.exists("/aerofleet/local.lua") then
  local ok, over = pcall(dofile, "/aerofleet/local.lua")
  if ok and type(over) == "table" then merge(cfg, over) end
end

return cfg
