-- Kayitli konumlar (waypoint).
-- /waypoints.db: { {id=, name=, color=colors.X, x=, y=, z=}, ... } (textutils.serialize).
-- Kok dizinde ve sade bicimde durur: baska programlar (arac / drone otopilotu) da okuyabilir.
--   waypoints.list, waypoints.get(id), waypoints.pos(w)
--   waypoints.put(w) -> kayit, basarili_mi   (w.id yoksa yeni, varsa gunceller)
--   waypoints.remove(id) -> basarili_mi
--   waypoints.sorted(konum) -> { {w=, r=rota}, ... } yakindan uzaga (konum yoksa isme gore)
-- Her degisiklikte OS.emit("waypoints").
local FILE = "/waypoints.db"
local W = {
  title = "Kayitli konumlar", FILE = FILE, NAME_MAX = 16,
  COLORS = {
    colors.red, colors.orange, colors.yellow, colors.lime, colors.green, colors.cyan,
    colors.lightBlue, colors.blue, colors.purple, colors.magenta, colors.pink, colors.white,
  },
  list = {}, nextId = 1,
}

local function load()
  local d = U.readTable(FILE)
  if not d then return end
  W.list, W.nextId = {}, 1
  for _, w in ipairs(d) do
    if type(w) == "table" and tonumber(w.x) and tonumber(w.y) and tonumber(w.z) then
      w.id = tonumber(w.id) or 0
      W.list[#W.list + 1] = w
    end
  end
  for _, w in ipairs(W.list) do W.nextId = math.max(W.nextId, w.id + 1) end
  for _, w in ipairs(W.list) do
    if w.id < 1 then w.id = W.nextId; W.nextId = W.nextId + 1 end
    w.name = tostring(w.name or ("Konum " .. w.id))
    w.color = tonumber(w.color) or colors.white
  end
end

local function save()
  local ok = U.writeTable(FILE, W.list)
  OS.emit("waypoints")
  return ok
end

function W.start() load() end

function W.get(id)
  for _, w in ipairs(W.list) do if w.id == id then return w end end
end

function W.pos(w) return w and { x = w.x, y = w.y, z = w.z } end

function W.put(w)
  local old = w.id and W.get(w.id)
  if old then
    old.name, old.color, old.x, old.y, old.z = w.name, w.color, w.x, w.y, w.z
    return old, save()
  end
  w.id = W.nextId
  W.nextId = W.nextId + 1
  W.list[#W.list + 1] = w
  return w, save()
end

function W.remove(id)
  for i, w in ipairs(W.list) do
    if w.id == id then table.remove(W.list, i); return save() end
  end
  return true
end

function W.sorted(from)
  local out = {}
  for _, w in ipairs(W.list) do out[#out + 1] = { w = w, r = U.route(from, w) } end
  table.sort(out, function(a, b)
    if a.r and b.r then return a.r.dist + math.abs(a.r.dy) < b.r.dist + math.abs(b.r.dy) end
    return a.w.name:lower() < b.w.name:lower()
  end)
  return out
end

-- Yeni konum icin siradaki varsayilan renk
function W.nextColor() return W.COLORS[#W.list % #W.COLORS + 1] end

function W.status() return #W.list .. " konum", colors.lime end

return W
