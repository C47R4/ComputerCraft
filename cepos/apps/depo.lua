-- DEPO DURUMU: storage servisi uzerinden depo sunucularinin doluluk bilgisi. Klavye: r yenile.
local A = { name = "DEPO DURUMU", color = colors.lightBlue, single = true }

function A.summary()
  local S = OS.svc.storage
  local worst
  for _, list in pairs(S.replies) do
    for _, st in ipairs(list) do
      local v = tonumber(st.value) or 0
      if not worst or v > worst then worst = v end
    end
  end
  if worst then return "en dolu %" .. worst, worst >= 90 and colors.red or colors.black end
  return "doluluk", colors.black
end

function A.new()
  local S = OS.svc.storage
  S.refresh()
  local self = {}

  function self.reopen() S.refresh() end
  function self.title() return "DEPO DURUMU" end

  function self.draw()
    local W = UI.W
    local L = UI.list("depo")
    local ids = {}
    for id in pairs(S.replies) do ids[#ids + 1] = id end
    table.sort(ids)
    if #ids == 0 then
      if U.now() - S.sentAt < 3 then L:row({ UI.T(" Soruluyor...", colors.yellow) })
      else L:para("Cevap yok. Depo sunucusu (storage_server.lua) acik ve menzilde mi?", colors.red, nil, 1) end
    end
    for _, id in ipairs(ids) do
      L:header("Depo sunucusu #" .. id)
      for _, st in ipairs(S.replies[id]) do
        local v = tonumber(st.value) or 0
        local col = v >= 90 and colors.red or (v >= 70 and colors.orange or colors.lime)
        L:row({ UI.T(U.padr(" " .. tostring(st.name), 10), colors.white), UI.B(v / 100, W - 16, col),
          UI.T(("%4d%%"):format(v), colors.white) })
      end
    end
    L:blank()
    L:button("YENILE (R)", colors.lightGray, S.refresh)
    L:draw(2, UI.H)
  end

  function self.event(ev)
    if ev[1] == "char" and ev[2] == "r" then S.refresh(); return true end
    return false
  end

  return self
end

return A
