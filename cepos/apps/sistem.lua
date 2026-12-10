-- SISTEM: cihaz bilgisi, servislerin durumu (dokun: yeniden baslat), hata kaydi,
-- GitHub'dan guncelleme, yeniden baslatma ve kabuga donus.
local A = { name = "SISTEM", color = colors.lightGray, single = true }

local REPO = "https://raw.githubusercontent.com/C47R4/ComputerCraft/"

local function branch()
  local f = fs.open(fs.combine(OS.root, "dal.txt"), "r")
  if not f then return "main" end
  local b = (f.readLine() or ""):gsub("%s", "")
  f.close()
  return b ~= "" and b or "main"
end

local function errCount()
  local n = 0
  for _, l in ipairs(OS.logs) do if l.err then n = n + 1 end end
  return n
end

function A.summary()
  local bad = 0
  for _, s in ipairs(OS.services) do
    if s.err or (s.def.loop and not s.co) then bad = bad + 1 end
  end
  local t = "v" .. OS.version .. ", " .. #OS.services .. " servis"
  if bad > 0 then return t .. ", " .. bad .. " sorunlu", colors.red end
  return t, colors.black
end

-- Kurulum betigini indirip calistirir (betik bitince yeniden baslatir)
local function update()
  if not http then OS.notify("HTTP kapali (sunucu ayari)", colors.red); return end
  local b = branch()
  local res, err = http.get(REPO .. b .. "/cepos/install.lua")
  if not res then OS.notify("Indirilemedi: " .. tostring(err), colors.red, 6); return end
  local body = res.readAll()
  res.close()
  local fn, lerr = load(body, "@install.lua", "t", _ENV)
  if not fn then OS.notify("Kurulum betigi bozuk: " .. tostring(lerr), colors.red, 6); return end
  term.setBackgroundColor(colors.black)
  term.setTextColor(colors.white)
  term.clear()
  term.setCursorPos(1, 1)
  local ok, e = pcall(fn, b)
  if not ok then
    print("Guncelleme hatasi:")
    print(tostring(e))
    print("Bir tusa bas...")
    os.pullEvent("key")
    OS.log("guncelleme: " .. tostring(e), true)
  end
  OS.redraw()
end

function A.new()
  local self = {}
  local screen = "main"     -- main | log
  local armed = {}          -- iki kez basilmasi gereken dugmeler: ad -> zaman

  local function twice(name, fn)
    return function()
      if armed[name] and U.now() - armed[name] < 2 then armed[name] = nil; fn()
      else armed[name] = U.now(); OS.notify("Onay icin tekrar bas", colors.yellow, 2) end
    end
  end

  local function drawMain()
    local W = UI.W
    local L = UI.list("sistem")
    L:header("CIHAZ")
    L:row({ UI.T(" ID ", colors.lightGray), UI.T(tostring(os.getComputerID()), colors.white),
      UI.T(os.getComputerLabel() and ("  " .. os.getComputerLabel()) or "", colors.gray) })
    L:row({ UI.T(" CepOS ", colors.lightGray), UI.T("v" .. OS.version, colors.white), UI.T("  dal: " .. branch(), colors.gray) })
    local free = fs.getFreeSpace and fs.getFreeSpace("/") or 0
    L:row({ UI.T(" Disk bos ", colors.lightGray), UI.T(U.num(free / 1024) .. " KB", free < 32 * 1024 and colors.red or colors.white) })
    L:row({ UI.T(" Acik ", colors.lightGray), UI.T(U.dur(os.clock()), colors.white) })
    L:header("SERVISLER")
    for _, s in ipairs(OS.services) do
      local st, col = OS.serviceStatus(s)
      local name = s.name
      L:row({ UI.T(" " .. U.padr(name, 10), colors.white), UI.T(U.fit(st, W - 11), col) }, function()
        OS.restartService(name)
        OS.notify(name .. " yeniden baslatildi", colors.lime)
      end)
      if s.err then L:para(s.err, colors.red, nil, 3) end
    end
    L:row({ UI.T(" dokun: yeniden baslat", colors.gray) })
    L:header("KAYIT")
    local n = errCount()
    L:button("KAYDI GOR (" .. #OS.logs .. (n > 0 and (", " .. n .. " hata") or "") .. ")",
      n > 0 and colors.orange or colors.lightGray, function() screen = "log" end)
    L:blank()
    L:button("GUNCELLE (GitHub, 2x bas)", colors.lime, twice("update", update))
    L:button("YENIDEN BASLAT (2x bas)", colors.lightGray, twice("reboot", function() os.reboot() end))
    L:button("KABUGA DON (CraftOS)", colors.lightGray, twice("quit", OS.quit))
    L:draw(2, UI.H)
  end

  local function drawLog()
    local L = UI.list("sistem:log")
    if #OS.logs == 0 then L:row({ UI.T(" Kayit bos.", colors.gray) }) end
    for i = #OS.logs, 1, -1 do
      local l = OS.logs[i]
      L:para(U.dur(U.now() - l.t) .. " once: " .. l.msg, l.err and colors.orange or colors.lightGray, nil, 1)
    end
    L:blank()
    L:para("Hatalar /cepos/hata.log dosyasina da yazilir.", colors.gray, nil, 1)
    L:draw(2, UI.H)
  end

  function self.title() return screen == "log" and "KAYIT" or "SISTEM" end
  function self.draw() if screen == "log" then drawLog() else drawMain() end end
  function self.back() if screen == "log" then screen = "main"; return true end; return false end
  return self
end

return A
