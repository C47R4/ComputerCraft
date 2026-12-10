-- Madenci kontrolcusu (hivemind) baglantisi. SALT OKUNUR: kontrolcuye sadece soru sorar
-- ("hivemind_view" protokolu), turtle'lara hicbir mesaj gondermez.
--   hive.connected(), hive.data() -> durum (teams, turtles, alerts, outposts, byId, byTeam, alertByKey)
--   hive.ask(mesaj) -> istek no,  hive.onMsg(tur, fn(mesaj)) : v_index / v_chunk gibi cevaplara abone ol
--   hive.connText() -> "BAGLI" / "KOPUK" / ..., renk
-- Yeni kritik/uyari seviyesindeki alarmlar ust cubukta bildirilir.
local PROTO = "hivemind_view"
local REFRESH = 2        -- (sn) durum yenileme
local LOST_AFTER = 10    -- (sn) bu kadar cevap gelmezse "baglanti yok"
local HELLO_SLOW = 60    -- (sn) kontrolcu bu kadar suredir yoksa seyrek ara
local DIR = "/pmap"
local STATUS_FILE = DIR .. "/status.db"

local SEV_N = { crit = 3, warn = 2, info = 1 }
local SEV_COLOR = { crit = colors.red, warn = colors.orange, info = colors.lightBlue }

local H = {
  title = "Madenci baglantisi", PROTO = PROTO, REFRESH = REFRESH, SEV_N = SEV_N, SEV_COLOR = SEV_COLOR,
  ctl = nil, lastReply = 0, lastHello = 0, rid = 0, searchSince = nil,
  st = nil, statusAt = 0, statusSent = 0, statusSaved = 0,
  handlers = {}, seen = nil,
}

local function now() return U.now() end

function H.connected() return H.ctl ~= nil and now() - H.lastReply < LOST_AFTER end
function H.data() return H.st end
function H.turtle(id) return H.st and H.st.byId[id] end

function H.onMsg(t, fn)
  H.handlers[t] = H.handlers[t] or {}
  table.insert(H.handlers[t], fn)
end

function H.ask(msg)
  if not H.ctl then return nil end
  H.rid = H.rid + 1
  msg.rid = H.rid
  OS.svc.net.send(H.ctl, msg, PROTO)
  return msg.rid
end

local function index(S)
  S.byId, S.byTeam, S.alertByKey = {}, {}, {}
  for _, k in ipairs({ "teams", "turtles", "alerts", "outposts" }) do
    if type(S[k]) ~= "table" then S[k] = {} end
  end
  for _, t in ipairs(S.turtles) do S.byId[t.id] = t end
  for _, t in ipairs(S.teams) do S.byTeam[t.name] = t end
  for _, a in ipairs(S.alerts) do S.alertByKey[a.key] = a end
  table.sort(S.alerts, function(a, b)
    if a.acked ~= b.acked then return not a.acked end
    if SEV_N[a.sev] ~= SEV_N[b.sev] then return (SEV_N[a.sev] or 0) > (SEV_N[b.sev] or 0) end
    return (a.age or 0) < (b.age or 0)
  end)
end

local function saveStatus()
  local s = H.st
  if not s then return end
  U.writeTable(STATUS_FILE, { teams = s.teams, turtles = s.turtles, alerts = s.alerts, outposts = s.outposts,
    at = H.statusAt })
end

local function loadStatus()
  local d = U.readTable(STATUS_FILE)
  if not d or type(d.turtles) ~= "table" then return end
  index(d)
  H.st, H.statusAt = d, d.at or 0
end

-- Yeni (gorulmemis, gizlenmemis) uyarilari bildir. Ilk durumda sadece hatirla.
local function notifyAlerts(S)
  local seen, first = {}, H.seen == nil
  for _, a in ipairs(S.alerts) do
    if not a.acked and (a.sev == "crit" or a.sev == "warn") then
      seen[a.key] = true
      if not first and not H.seen[a.key] then
        OS.notify("! " .. tostring(a.text), SEV_COLOR[a.sev], 6)
      end
    end
  end
  H.seen = seen
end

local function onNet(sender, msg)
  if type(msg) ~= "table" then return false end
  if msg.t == "v_hello" then
    if msg.ver == nil then return false end   -- baska bir cep bilgisayarinin aramasi
    if not H.ctl or not H.connected() then H.ctl = sender end
    if sender == H.ctl then H.lastReply = now() end
    return true
  end
  if sender ~= H.ctl then return false end
  H.lastReply = now()
  if msg.t == "v_status" then
    index(msg)
    H.st, H.statusAt = msg, now()
    notifyAlerts(msg)
    if now() - H.statusSaved > 30 then H.statusSaved = now(); pcall(saveStatus) end
    OS.emit("hive")
    return true
  end
  local redraw = false
  for _, fn in ipairs(H.handlers[msg.t] or {}) do
    if fn(msg) then redraw = true end
  end
  return redraw
end

function H.start()
  if not fs.exists(DIR) then fs.makeDir(DIR) end
  pcall(loadStatus)
  OS.svc.net.on(PROTO, onNet)
end

function H.stop() pcall(saveStatus) end

function H.tick(t)
  if not OS.svc.net.modem then return end
  if not H.connected() then
    if H.ctl and t - H.lastReply > 2 * LOST_AFTER then H.ctl = nil end
    H.searchSince = H.searchSince or t
    local every = (t - H.searchSince > HELLO_SLOW) and 15 or 3
    if t - H.lastHello >= every then
      H.lastHello = t
      OS.svc.net.broadcast({ t = "v_hello" }, PROTO)
    end
  else
    H.searchSince = nil
  end
  if H.ctl and t - H.statusSent >= REFRESH then
    H.statusSent = t
    H.ask({ t = "v_status" })
  end
end

function H.connText()
  if H.connected() then
    local age = now() - H.statusAt
    if age > 2 * REFRESH + 1 then return U.dur(age), colors.orange end
    return "BAGLI", colors.lime
  elseif H.ctl then return "KOPUK", colors.red end
  if not OS.svc.net.modem then return "MODEM YOK", colors.red end
  if H.searchSince and now() - H.searchSince > HELLO_SLOW then return "YOK", colors.lightGray end
  return "ARIYOR", colors.orange
end

-- Kontrolcu uzun suredir yok mu (hivemind kurulmamis olabilir)
function H.absent() return H.searchSince ~= nil and now() - H.searchSince > HELLO_SLOW end

-- Ekibin lideri (konumu bilinen); yoksa konumu bilinen ilk uye
function H.teamLeader(team)
  local s = H.st
  if not (s and team) then return nil end
  for _, m in ipairs(team.members or {}) do
    if m.slot == "leader" and s.byId[m.id] and s.byId[m.id].pos then return m.id end
  end
  for _, m in ipairs(team.members or {}) do
    if s.byId[m.id] and s.byId[m.id].pos then return m.id end
  end
end

-- Cevrimici turtle sayisi, toplam, gizlenmemis uyari sayisi, en kotu seviye
function H.summary()
  local s = H.st
  if not s then return nil end
  local on, n, worst = 0, 0, nil
  for _, t in ipairs(s.turtles) do if t.online then on = on + 1 end end
  for _, a in ipairs(s.alerts) do
    if not a.acked and a.sev ~= "info" then
      n = n + 1
      if not worst or SEV_N[a.sev] > SEV_N[worst] then worst = a.sev end
    end
  end
  return on, #s.turtles, n, worst
end

function H.status() return H.connText() end

return H
