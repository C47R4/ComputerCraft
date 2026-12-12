-- Ana ekran: uygulamalar (her birinin altinda servislerden gelen kisa ozet) ve saat.
-- Klavye: 1-9 uygulamayi acar.
local A = { name = "CEP OS", hidden = true }

function A.new()
  local self = {}
  local list = {}

  function self.title()
    local h = OS.svc.hive
    if h.data() or h.ctl then return "CEP OS", h.connText() end
    return "CEP OS"
  end

  function self.draw()
    local W, H = UI.W, UI.H
    list = {}
    local y = 2
    for i, def in ipairs(OS.appOrder) do
      if y + 1 > H - 3 then break end
      list[#list + 1] = def
      local bg = def.color or colors.lightGray
      local sub, subCol = "", colors.gray
      if def.summary then
        local ok, s, c = pcall(def.summary)
        if ok then sub, subCol = s or "", c or colors.black end
      end
      local function open() OS.open(def.id) end
      UI.fillLine(y, bg)
      UI.text(2, y, i .. " " .. def.name, UI.ink(bg), bg)
      UI.fillLine(y + 1, bg)
      UI.text(2, y + 1, U.fit(sub, W - 2), subCol, bg)
      UI.area(1, y, W, y + 1, open)
      y = y + 2
    end
    local C = OS.svc.clock
    local night = C.night()
    local tag = night and "GECE" or "GUNDUZ"
    UI.text(2, H - 2, U.fit("GUN " .. C.day(), W - #tag - 3), colors.lightGray)
    UI.text(W - #tag, H - 2, tag, night and colors.orange or colors.yellow)
    UI.text(1, H, U.fit(" Kisayol: 1-" .. #list, W), colors.gray)
  end

  function self.event(ev)
    if ev[1] == "char" then
      local n = tonumber(ev[2])
      if n and list[n] then OS.open(list[n].id); return true end
    end
    return false
  end

  return self
end

return A
