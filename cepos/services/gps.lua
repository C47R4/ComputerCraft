-- Konum servisi (GPS). Ayri gorevde calisir (gps.locate beklerken sistem donmaz).
--   gps.me            : son bilinen konum {x,y,z} (eski olabilir), gps.at: zamani
--   gps.pos(maxYas)   : taze konum (varsayilan 10 sn) ya da nil -- komut gondermeden once bunu kullanin
--   gps.heading()     : yurume yonu (derece, kuzeyden saat yonu) ya da nil
-- Her yeni konumda OS.emit("gps", konum). On plandaki uygulamanin tanimi gpsFast = true ise
-- (harita, pusula...) ya da drone takipteyse saniyede iki kez, yoksa 3 sn'de bir olcer.
local G = { title = "Konum (GPS)", me = nil, at = 0, hist = {}, head = nil, headAt = 0, misses = 0 }
local FRESH = 10

function G.pos(maxAge)
  if G.me and U.now() - G.at <= (maxAge or FRESH) then return G.me end
end

function G.heading()
  if G.head and U.now() - G.headAt < 30 then return G.head end
end

local function fast()
  local d = OS.fgDef()
  if d and d.gpsFast then return true end
  local dr = OS.svc.drone
  return dr and dr.following and dr.following() or false
end

function G.loop()
  while true do
    local f = fast()
    local x, y, z = gps.locate(f and 0.5 or 1)
    if x then
      local p = { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
      local t = U.now()
      G.me, G.at, G.misses = p, t, 0
      local h = G.hist
      h[#h + 1] = { x = x, z = z, t = t }
      while #h > 0 and t - h[1].t > 8 do table.remove(h, 1) end
      local o = h[1]
      if o and (x - o.x) ^ 2 + (z - o.z) ^ 2 >= 4 then
        G.head, G.headAt = U.angleOf(x - o.x, z - o.z), t
      end
      OS.emit("gps", p)
      local d = OS.fgDef()
      if d and (d.gpsFast or d.id == "home") then OS.redraw() end
    else
      G.misses = G.misses + 1
    end
    os.sleep(f and 0.5 or 3)
  end
end

function G.status()
  if G.pos() then return U.key(G.me), colors.lime end
  if G.me then return "eski: " .. U.dur(U.now() - G.at), colors.orange end
  return "GPS yok", colors.orange
end

return G
