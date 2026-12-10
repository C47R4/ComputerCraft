-- Drone baglantisi (drone/drone.lua ile ayni "kargo_drone" protokolu):
--   {t="find"} -> drone {t="here", name}
--   {t="cmd", fwd, side, up, yaw, winch}: drone 1 sn icinde yenisi gelmezse komutu sifirlar,
--     bu yuzden elle kumandada (drone.stream(true)) 0.15 sn'de bir gonderilir.
--   {t="act", a="arm|kill|auto|home|sethome|log|call|follow", x, y, z}
--   {t="act", a="fpos", x, y, z}: takipteyken (pesime) saniyede bir oyuncunun konumu; drone
--     uygulamasi kapaliyken de gider.
--   drone, son 5 sn'de komut gonderen kumandalara 4 Hz {t="tel", goal=..., pos, alt, msg...} yollar.
-- API:
--   drone.cfg (secili drone: cfg.drone id, cfg.name), drone.live(), drone.tel, drone.pos
--   drone.act(a), drone.goTo({x,y,z}) (o noktaya "cagir"), drone.find(), drone.found, drone.pick(id, ad)
--   drone.setAxes({fwd,side,up,yaw,winch}), drone.stream(acik), drone.following()
--   drone.say(metin) / drone.message() : kumanda notlari
local PROTO = "kargo_drone"
local CFG = "/remote.cfg"   -- drone/remote.lua ile ayni dosya (eski kumandanin secimi korunur)
local STREAM_DT = 0.15

local D = {
  title = "Drone baglantisi", PROTO = PROTO,
  cfg = {}, axes = {},
  tel = nil, telAt = 0, pos = nil, posAt = 0,
  note = nil, noteAt = 0, found = {}, findAt = 0, killAt = 0,
  follow = nil,        -- pesime: { since, sentAt }
  streaming = false, streamTimer = nil, savedAt = 0,
}

local function now() return U.now() end

local function save() U.writeTable(CFG, D.cfg) end

function D.live() return D.tel ~= nil and now() - D.telAt < 2 end
function D.say(s) D.note, D.noteAt = s, now(); OS.redraw() end
function D.following() return D.follow ~= nil end

function D.send(msg)
  if not D.cfg.drone then return false end
  return OS.svc.net.send(D.cfg.drone, msg, PROTO)
end

local function sendCmd()
  local a = D.axes
  D.send({ t = "cmd", fwd = a.fwd or 0, side = a.side or 0, up = a.up or 0, yaw = a.yaw or 0, winch = a.winch or 0 })
end

-- Elle kumanda eksenleri (-1..1). Degisince hemen gonderilir.
function D.setAxes(a)
  local changed = false
  for _, k in ipairs({ "fwd", "side", "up", "yaw", "winch" }) do
    if (a[k] or 0) ~= (D.axes[k] or 0) then changed = true end
  end
  D.axes = a
  if changed then sendCmd() end
end

-- Elle kumanda akisi: acikken eksenler surekli gonderilir; kapaninca sifirlanir
function D.stream(on)
  if on == D.streaming then return end
  D.streaming = on
  if on then
    local function step()
      if not D.streaming then return end
      sendCmd()
      D.streamTimer = OS.after(STREAM_DT, step)
    end
    step()
  else
    OS.cancel(D.streamTimer)
    D.streamTimer = nil
    D.axes = {}
    sendCmd()
  end
end

-- Bir noktaya cagir (drone hedefin biraz yanina iner)
local function sendTo(a, p)
  D.send({ t = "act", a = a, x = p.x + 0.5, y = p.y, z = p.z + 0.5 })
end

function D.goTo(p)
  if not (D.cfg.drone and p) then return false end
  D.follow = nil
  sendTo("call", p)
  D.say(("Gidiyor: %d %d %d"):format(p.x, p.y, p.z))
  return true
end

function D.act(a)
  if not D.cfg.drone then return end
  if a == "call" or a == "follow" then
    local me = OS.svc.gps.pos()
    if not me then D.say("GPS yok, konumun bilinmiyor"); return end
    sendTo(a, me)
    if a == "follow" then
      D.follow = { since = now(), sentAt = now() }
      D.say("Takip: inmesi icin IN")
    else
      D.follow = nil
      D.say(("Konumuna geliyor: %d %d %d"):format(me.x, me.y, me.z))
    end
    return
  end
  if a == "home" or a == "arm" then D.follow = nil end
  if a == "home" then D.say("Eve gonderildi") end
  if a == "kill" then
    if now() - D.killAt < 1.5 then D.say("ACIL DURDURMA gonderildi"); D.killAt = 0
    else D.killAt = now(); D.say("Acil durdurma: 1.5 sn icinde tekrar bas") end
  end
  D.send({ t = "act", a = a })
end

function D.find()
  D.found, D.findAt = {}, now()
  OS.svc.net.broadcast({ t = "find" }, PROTO)
end

function D.pick(id, name)
  if id ~= D.cfg.drone then D.tel, D.telAt, D.pos, D.posAt = nil, 0, nil, 0; D.cfg.lastPos = nil end
  D.cfg.drone, D.cfg.name = id, name
  save()
end

-- Mesaj satiri: once kumanda notu (yeniyse), sonra drone'un mesaji
function D.message()
  if D.note and now() - D.noteAt < 4 then return D.note, colors.yellow end
  if D.live() and D.tel.msg and D.tel.msg ~= "" then return D.tel.msg, colors.white end
  if not D.live() then return "Bu cihazin ID'si: " .. os.getComputerID(), colors.gray end
end

local function onNet(sender, msg)
  if type(msg) ~= "table" then return false end
  if msg.t == "here" then
    for _, e in ipairs(D.found) do
      if e.id == sender then e.name = msg.name; return OS.fg() == "drone" end
    end
    D.found[#D.found + 1] = { id = sender, name = msg.name }
    return OS.fg() == "drone"
  elseif msg.t == "tel" and sender == D.cfg.drone then
    D.tel, D.telAt = msg, now()
    local p = msg.pos
    if type(p) == "table" and type(p.x) == "number" then
      D.pos = { x = math.floor(p.x + 0.5), y = math.floor((p.y or msg.alt or 0) + 0.5), z = math.floor(p.z + 0.5) }
      D.posAt = now()
    end
    if msg.name and msg.name ~= D.cfg.name then D.cfg.name = msg.name; save() end
    if D.follow == nil and msg.mode == "travel" and msg.goal == "follow" then
      D.follow = { since = now(), sentAt = 0 }   -- telefon yeniden acildi, takip suruyor
    end
    -- 4 Hz geldigi icin sadece drone ekranini sik yenile (harita zaten 0.5 sn'de bir cizilir)
    return OS.fg() == "drone"
  end
  return false
end

function D.start()
  local d = U.readTable(CFG)
  if d then
    D.cfg = d
    if type(d.lastPos) == "table" and d.lastPos.x then D.pos, D.posAt = d.lastPos, d.lastPosAt or 0 end
  end
  OS.svc.net.on(PROTO, onNet)
end

-- Son bilinen konumu sakla (yeniden acilista haritada gorunsun)
local function savePos()
  if D.pos and D.posAt > (D.cfg.lastPosAt or 0) then
    D.cfg.lastPos, D.cfg.lastPosAt = D.pos, D.posAt
    save()
  end
end

function D.stop()
  if D.streaming then D.stream(false) end
  savePos()
end

-- Her 0.5 sn: takipteyken konumu gonder; arada son konumu sakla
function D.tick(t)
  if t - D.savedAt > 30 then D.savedAt = t; savePos() end
  local f = D.follow
  if not f then return end
  -- drone takipten cikti mi (IN, elle kumanda, acil durdurma, baska telefon...)
  if D.live() and t - f.since > 3 and (D.tel.mode ~= "travel" or D.tel.goal ~= "follow") then
    D.follow = nil
    D.say("Takip bitti")
    return
  end
  local me = OS.svc.gps.pos(5)
  if t - f.sentAt >= 1 and me then
    f.sentAt = t
    sendTo("fpos", me)
  end
end

function D.status()
  if not D.cfg.drone then return "drone secilmedi", colors.lightGray end
  local n = tostring(D.cfg.name or "drone") .. " #" .. D.cfg.drone
  if D.live() then return n .. " BAGLI", colors.lime end
  return n .. " yok", colors.orange
end

return D
