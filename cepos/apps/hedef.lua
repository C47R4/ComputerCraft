-- HEDEF SEC (gizli; harita ve pusula acar): kayitli konumlar, drone, turtle'lar, karakollar,
-- uyari noktalari. Secince hedef servisine yazar ve kapanir (OS.finish(hedef)).
local A = { name = "HEDEF SEC", hidden = true, gpsFast = true }

local SEV_COLOR = { crit = colors.red, warn = colors.orange, info = colors.lightBlue }

function A.new()
  local self = {}

  local function choose(h) return function() OS.svc.target.set(h); OS.finish(h) end end

  function self.draw()
    local W = UI.W
    local T, hive, me = OS.svc.target, OS.svc.hive, OS.svc.gps.me
    local L = UI.list("hedef")
    local cur = T.get()
    if cur then
      L:button("HEDEFI KALDIR (" .. T.label() .. ")", colors.lightGray, function() T.clear(); OS.finish() end)
    end
    L:header("KONUMLARIM")
    L:button("+ YENI KONUM EKLE", colors.lime, function()
      OS.open("konumlar", { new = true }, function(w)
        if w then
          local h = { kind = "wp", id = w.id }
          T.set(h)
          OS.finish(h)
        end
      end)
    end)
    local cw = cur and cur.kind == "wp" and OS.svc.waypoints.get(cur.id)
    if cw then
      local id = cw.id
      L:button("DUZENLE: " .. cw.name, colors.lightGray, function() OS.open("konumlar", { edit = id }) end)
    end
    for _, e in ipairs(OS.svc.waypoints.sorted(me)) do
      local wp = e.w
      L:row({ UI.T(" ", nil, wp.color), UI.T(" " .. U.padr(wp.name, 9) .. " ", colors.white),
        UI.T(U.fit(e.r and U.routeShort(e.r) or U.key(wp), W - 12), colors.lightGray) }, choose({ kind = "wp", id = wp.id }))
    end
    local dp = OS.svc.drone.pos
    if dp then
      L:header("DRONE")
      local r = U.route(me, dp)
      L:row({ UI.T(" D drone ", colors.orange), UI.T(U.fit(r and U.routeShort(r) or U.key(dp), W - 9), colors.lightGray) },
        choose({ kind = "drone" }))
    end
    local s = hive.data()
    if not s then
      L:para("Madenci kontrolcusunden veri yok.", colors.gray)
    else
      local list = {}
      for _, t in ipairs(s.turtles) do
        if t.pos then list[#list + 1] = { t = t, r = U.route(me, t.pos) } end
      end
      table.sort(list, function(a, b)
        if a.r and b.r then return a.r.dist + math.abs(a.r.dy) < b.r.dist + math.abs(b.r.dy) end
        return a.t.id < b.t.id
      end)
      L:header("TURTLE'LAR" .. (me and " (yakindan)" or ""))
      for _, e in ipairs(list) do
        local t = e.t
        local col = t.online and colors.white or colors.red
        local where = e.r and U.routeShort(e.r) or U.key(t.pos)
        L:row({ UI.T(("%s#%-4d"):format(t.char or "?", t.id), col), UI.T(U.fit(where, W - 7), colors.lightGray) },
          choose({ kind = "turtle", id = t.id }))
      end
      if #s.outposts > 0 then
        L:header("KARAKOLLAR")
        for _, o in ipairs(s.outposts) do
          if o.pos then
            local r = U.route(me, o.pos)
            L:row({ UI.T(" K " .. U.fit(o.name, 8) .. " ", colors.orange),
              UI.T(U.fit(r and U.routeShort(r) or U.key(o.pos), W - 12), colors.lightGray) },
              choose({ kind = "pos", pos = o.pos, label = "K " .. o.name }))
          end
        end
      end
      local any = false
      for _, a in ipairs(s.alerts) do
        if a.pos and not a.mid then
          if not any then L:header("UYARI NOKTALARI"); any = true end
          L:row({ UI.T(" ! " .. U.fit(a.text, W - 3), SEV_COLOR[a.sev] or colors.white) },
            choose({ kind = "pos", pos = a.pos, label = "uyari" }))
        end
      end
    end
    L:draw(2, UI.H)
  end

  return self
end

return A
