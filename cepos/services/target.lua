-- Hedef servisi: butun uygulamalarin ortak hedefi (harita, pusula, madenci, konumlar...).
-- Hedef bicimleri:
--   { kind = "turtle", id }  { kind = "wp", id }  { kind = "drone" }  { kind = "pos", pos = {x,y,z}, label }
--   target.get(), target.set(h), target.clear(), target.is(kind, id)
--   target.pos() -> {x,y,z} | nil (turtle/drone canli izlenir), target.label(), target.route() (senden)
-- Degisince OS.emit("target", h). Hedef yeniden acilista hatirlanir.
local FILE = fs.combine(OS.root, "hedef.db")
local T = { title = "Hedef", cur = nil }

function T.get() return T.cur end

function T.set(h)
  T.cur = h
  U.writeTable(FILE, { h = h })
  OS.emit("target", h)
  OS.redraw()
end

function T.clear() T.set(nil) end

function T.is(kind, id) return T.cur ~= nil and T.cur.kind == kind and (id == nil or T.cur.id == id) end

function T.pos(h)
  h = h or T.cur
  if not h then return nil end
  if h.kind == "turtle" then
    local m = OS.svc.hive.turtle(h.id)
    return m and m.pos
  end
  if h.kind == "drone" then return OS.svc.drone.pos end
  if h.kind == "wp" then return OS.svc.waypoints.pos(OS.svc.waypoints.get(h.id)) end
  return h.pos
end

function T.label(h)
  h = h or T.cur
  if not h then return "-" end
  if h.kind == "turtle" then return "#" .. h.id end
  if h.kind == "drone" then return "DRONE" end
  if h.kind == "wp" then
    local w = OS.svc.waypoints.get(h.id)
    return w and w.name or "silinmis konum"
  end
  return h.label or U.key(h.pos)
end

function T.route() return U.route(OS.svc.gps.me, T.pos()) end

function T.start()
  local d = U.readTable(FILE)
  if d and type(d.h) == "table" then T.cur = d.h end
  -- silinen konum hedefse hedefi kaldir
  OS.on("waypoints", function()
    if T.cur and T.cur.kind == "wp" and not OS.svc.waypoints.get(T.cur.id) then T.clear() end
  end)
end

function T.status()
  if not T.cur then return "yok", colors.lightGray end
  return T.label(), colors.yellow
end

return T
