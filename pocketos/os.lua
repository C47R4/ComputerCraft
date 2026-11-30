-- PocketOS: Advanced Pocket Computer icin basit isletim sistemi.
--
-- * Ana ekranda sadece yuklu uygulamalar gorunur (sayfa basina 2 x 3 = 6 uygulama)
-- * Birden fazla sayfa varsa alttaki < > tuslari ile sayfa degisir
--   (fare tekerlegi ve sol/sag ok tuslari da calisir)
-- * Uygulamaya dokununca acilir; sag ustteki X ile her zaman kapanir
--
-- Uygulamalar /pocketos/apps/<id>/ klasorundedir:
--   main.lua  -> uygulamanin kendisi (normal bir CC programi gibi yazilir)
--   info.lua  -> (istege bagli) { name = "...", order = 1, color = colors.x, textColor = colors.y, icon = {"7 karakter", "...", "..."} }

local VERSION = "0.1"
local ROOT = "/pocketos"
local APPS_DIR = ROOT .. "/apps"

local screen = term.current()
local W, H = screen.getSize()

local COLS, ROWS = 2, 3
local PER_PAGE = COLS * ROWS
local CELL_W = math.floor(W / COLS)
local CELL_H = 5
local GRID_TOP = 3
local ICON_W, ICON_H = 7, 3
local CLOSE_W = 3

local theme = {
  bg = colors.black,
  bar = colors.gray,
  barText = colors.white,
  label = colors.white,
  nav = colors.lightGray,
  navText = colors.black,
  navOff = colors.gray,
  close = colors.red,
  closeText = colors.white,
}

local apps = {}
local page = 1
local running = nil -- { app, win, co, filter, dead, title }
local EXIT = {}     -- pos.exit() icin ozel hata degeri

---------------------------------------------------------------- yardimcilar
local function fill(t, x, y, w, h, bg)
  t.setBackgroundColor(bg)
  local line = string.rep(" ", w)
  for i = 0, h - 1 do
    t.setCursorPos(x, y + i)
    t.write(line)
  end
end

local function writeAt(t, x, y, text, fg, bg)
  t.setCursorPos(x, y)
  if fg then t.setTextColor(fg) end
  if bg then t.setBackgroundColor(bg) end
  t.write(text)
end

local function fit(text, width)
  text = tostring(text)
  if #text > width then return text:sub(1, math.max(0, width - 1)) .. "." end
  return text
end

local function center(width, text)
  return math.floor((width - #text) / 2) + 1
end

local function pageCount()
  return math.max(1, math.ceil(#apps / PER_PAGE))
end

---------------------------------------------------------------- uygulamalar
local function defaultIcon(name)
  local c = name:sub(1, 1):upper()
  return { "       ", "   " .. c .. "   ", "       " }
end

local function loadApps()
  apps = {}
  if not fs.isDir(APPS_DIR) then return end
  for _, id in ipairs(fs.list(APPS_DIR)) do
    local dir = fs.combine(APPS_DIR, id)
    local main = fs.combine(dir, "main.lua")
    if fs.isDir(dir) and fs.exists(main) then
      local info = {}
      local infoPath = fs.combine(dir, "info.lua")
      if fs.exists(infoPath) then
        local fn = loadfile(infoPath, "t", { colors = colors, colours = colours })
        if fn then
          local ok, res = pcall(fn)
          if ok and type(res) == "table" then info = res end
        end
      end
      local name = tostring(info.name or id)
      apps[#apps + 1] = {
        id = id,
        dir = "/" .. dir,
        main = "/" .. main,
        name = name,
        order = tonumber(info.order) or 100,
        color = info.color or colors.lightGray,
        textColor = info.textColor or colors.black,
        icon = type(info.icon) == "table" and info.icon or defaultIcon(name),
      }
    end
  end
  table.sort(apps, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.name:lower() < b.name:lower()
  end)
  if page > pageCount() then page = pageCount() end
end

---------------------------------------------------------------- ana ekran
local function drawHomeBar()
  fill(screen, 1, 1, W, 1, theme.bar)
  writeAt(screen, 2, 1, "PocketOS", theme.barText, theme.bar)
  local clock = textutils.formatTime(os.time(), true)
  writeAt(screen, W - #clock, 1, clock, theme.barText, theme.bar)
end

local function cellPos(slot)
  local col = (slot - 1) % COLS
  local row = math.floor((slot - 1) / COLS)
  return col * CELL_W + 1, GRID_TOP + row * CELL_H
end

local function drawIcon(app, cx, cy)
  local ix = cx + math.floor((CELL_W - ICON_W) / 2)
  fill(screen, ix, cy, ICON_W, ICON_H, app.color)
  screen.setTextColor(app.textColor)
  for i = 1, ICON_H do
    local line = tostring(app.icon[i] or "")
    line = (line .. string.rep(" ", ICON_W)):sub(1, ICON_W)
    screen.setCursorPos(ix, cy + i - 1)
    screen.write(line)
  end
  local label = fit(app.name, CELL_W - 1)
  writeAt(screen, cx + center(CELL_W, label) - 1, cy + ICON_H, label, theme.label, theme.bg)
end

local function drawNav()
  local pages = pageCount()
  if pages <= 1 then return end
  local prevOn, nextOn = page > 1, page < pages
  writeAt(screen, 1, H, " < ", prevOn and theme.navText or theme.bg, prevOn and theme.nav or theme.navOff)
  writeAt(screen, W - CLOSE_W + 1, H, " > ", nextOn and theme.navText or theme.bg, nextOn and theme.nav or theme.navOff)
  local txt = page .. "/" .. pages
  writeAt(screen, center(W, txt), H, txt, theme.nav, theme.bg)
end

local function drawHome()
  screen.setCursorBlink(false)
  screen.setBackgroundColor(theme.bg)
  screen.clear()
  drawHomeBar()
  if #apps == 0 then
    local msg = "Yuklu uygulama yok"
    writeAt(screen, center(W, msg), math.floor(H / 2), msg, colors.lightGray, theme.bg)
    return
  end
  local first = (page - 1) * PER_PAGE
  for slot = 1, PER_PAGE do
    local app = apps[first + slot]
    if not app then break end
    drawIcon(app, cellPos(slot))
  end
  drawNav()
end

local function appAt(x, y)
  if y < GRID_TOP then return nil end
  local col = math.floor((x - 1) / CELL_W)
  local row = math.floor((y - GRID_TOP) / CELL_H)
  if col < 0 or col >= COLS or row < 0 or row >= ROWS then return nil end
  if (y - GRID_TOP) % CELL_H > ICON_H then return nil end -- ikon + etiket disindaki bosluk
  return apps[(page - 1) * PER_PAGE + row * COLS + col + 1]
end

local function setPage(p)
  p = math.max(1, math.min(pageCount(), p))
  if p ~= page then
    page = p
    drawHome()
  end
end

---------------------------------------------------------------- calisan uygulama
local function drawAppBar()
  if not running then return end
  fill(screen, 1, 1, W, 1, theme.bar)
  writeAt(screen, 2, 1, fit(running.title, W - CLOSE_W - 2), theme.barText, theme.bar)
  writeAt(screen, W - CLOSE_W + 1, 1, " x ", theme.closeText, theme.close)
end

local function closeApp()
  running = nil
  term.redirect(screen)
  loadApps()
  drawHome()
end

local function showError(err)
  local r = running
  r.dead = true
  local win = r.win
  win.setBackgroundColor(colors.black)
  win.clear()
  win.setCursorBlink(false)
  local prev = term.redirect(win)
  win.setCursorPos(1, 1)
  term.setTextColor(colors.red)
  print("Uygulama hatasi:")
  term.setTextColor(colors.white)
  print(tostring(err))
  term.setTextColor(colors.lightGray)
  print()
  print("Kapatmak icin sag ustteki X")
  term.redirect(prev)
end

local function makeApi(app)
  local api = { version = VERSION, appId = app.id, appDir = app.dir }
  function api.exit() error(EXIT, 0) end
  function api.setTitle(title)
    if running and running.app == app then
      running.title = tostring(title)
      drawAppBar()
    end
  end
  function api.getApps()
    local list = {}
    for i, a in ipairs(apps) do list[i] = { id = a.id, name = a.name } end
    return list
  end
  return api
end

local function resumeApp(ev)
  local r = running
  term.redirect(r.win)
  local ok, res
  if ev then
    ok, res = coroutine.resume(r.co, table.unpack(ev, 1, ev.n))
  else
    ok, res = coroutine.resume(r.co)
  end
  term.redirect(screen)
  if running ~= r then return end -- uygulama icinde kapandiysa
  if not ok then
    if res == EXIT then return closeApp() end
    return showError(res)
  end
  if coroutine.status(r.co) == "dead" then return closeApp() end
  r.filter = res
  r.win.restoreCursor()
end

local function launch(app)
  local win = window.create(screen, 1, 2, W, H - 1, true)
  win.setBackgroundColor(colors.black)
  win.setTextColor(colors.white)
  win.clear()
  win.setCursorPos(1, 1)
  running = { app = app, win = win, title = app.name }
  drawAppBar()

  local env = setmetatable({}, { __index = _G })
  env.shell = shell
  env.multishell = multishell
  env.pos = makeApi(app)
  local okReq, ccRequire = pcall(require, "cc.require")
  if okReq then env.require, env.package = ccRequire.make(env, app.dir) end

  local fn, err = loadfile(app.main, "t", env)
  if not fn then return showError(err) end
  running.co = coroutine.create(fn)
  resumeApp(nil)
end

local MOUSE = { mouse_click = true, mouse_up = true, mouse_drag = true, mouse_scroll = true }

local function handleAppEvent(ev)
  local name = ev[1]
  if name == "terminate" then return closeApp() end
  if MOUSE[name] then
    local x, y = ev[3], ev[4]
    if y == 1 then
      if name == "mouse_click" and x > W - CLOSE_W then closeApp() end
      return -- baslik cubugu uygulamaya gitmez
    end
    ev[4] = y - 1
  end
  if running.dead or not running.co then return end
  if running.filter == nil or running.filter == name then resumeApp(ev) end
end

---------------------------------------------------------------- ana ekran olaylari
local function handleHomeEvent(ev)
  local name = ev[1]
  if name == "mouse_click" then
    local x, y = ev[3], ev[4]
    if y == H and pageCount() > 1 then
      if x <= CLOSE_W then return setPage(page - 1) end
      if x > W - CLOSE_W then return setPage(page + 1) end
      return
    end
    local app = appAt(x, y)
    if app then launch(app) end
  elseif name == "mouse_scroll" then
    setPage(page + ev[2])
  elseif name == "key" then
    if ev[2] == keys.left then setPage(page - 1)
    elseif ev[2] == keys.right then setPage(page + 1) end
  elseif name == "term_resize" then
    W, H = screen.getSize()
    drawHome()
  end
end

---------------------------------------------------------------- baslangic
if not term.isColor() then
  printError("PocketOS dokunmatik ekran icin Advanced Pocket Computer ister.")
  return
end

loadApps()
drawHome()

local clockTimer = os.startTimer(1)
while true do
  local ev = table.pack(os.pullEventRaw())
  if ev[1] == "timer" and ev[2] == clockTimer then
    clockTimer = os.startTimer(1)
    if not running then drawHomeBar() end
  elseif running then
    handleAppEvent(ev)
  elseif ev[1] == "terminate" then
    -- ana ekranda Ctrl+T: kabuga don (gelistirme icin)
    screen.setBackgroundColor(colors.black)
    screen.setTextColor(colors.white)
    screen.clear()
    screen.setCursorPos(1, 1)
    print("PocketOS kapatildi.")
    return
  else
    handleHomeEvent(ev)
  end
end
