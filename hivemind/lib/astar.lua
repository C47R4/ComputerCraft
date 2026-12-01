-- Haritadaki bilinen gecilebilir hucreler uzerinde A* (kazamayan loaderlar icin)
local AStar = {}

local NB = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }

local function push(h, n)
  h[#h + 1] = n
  local i = #h
  while i > 1 do
    local p = math.floor(i / 2)
    if h[p].f <= h[i].f then break end
    h[p], h[i] = h[i], h[p]
    i = p
  end
end

local function pop(h)
  local top = h[1]
  local last = table.remove(h)
  local n = #h
  if n > 0 then
    h[1] = last
    local i = 1
    while true do
      local l, r, s = 2 * i, 2 * i + 1, i
      if l <= n and h[l].f < h[s].f then s = l end
      if r <= n and h[r].f < h[s].f then s = r end
      if s == i then break end
      h[s], h[i] = h[i], h[s]
      i = s
    end
  end
  return top
end

-- passable(x,y,z) -> bool. Baslangic hucresi her zaman gecerlidir.
-- Donus: path (baslangic haric), hedefe_ulasildi_mi
-- Hedefe ulasilamazsa hedefe en yakin ulasilabilir hucreye giden yol doner.
-- cost(x,y,z) (istege bagli): hucreye girme maliyeti (>= 1), ornegin kazilacak hucre daha pahali
function AStar.find(start, goal, passable, maxNodes, cost)
  if not start or not goal then return {}, false end
  maxNodes = maxNodes or 6000
  local sk = start.x .. "," .. start.y .. "," .. start.z
  local gk = goal.x .. "," .. goal.y .. "," .. goal.z
  if sk == gk then return {}, true end
  local function h(x, y, z)
    return math.abs(x - goal.x) + math.abs(y - goal.y) + math.abs(z - goal.z)
  end
  local open, g, parent, pos, closed = {}, { [sk] = 0 }, {}, { [sk] = start }, {}
  local best, bestH = sk, h(start.x, start.y, start.z)
  push(open, { x = start.x, y = start.y, z = start.z, k = sk, g = 0, f = bestH })
  local expanded = 0
  while #open > 0 do
    local cur = pop(open)
    if not closed[cur.k] then
      closed[cur.k] = true
      if cur.k == gk then best = gk; break end
      expanded = expanded + 1
      if expanded > maxNodes then break end
      if expanded % 500 == 0 then os.sleep(0) end
      for _, d in ipairs(NB) do
        local nx, ny, nz = cur.x + d[1], cur.y + d[2], cur.z + d[3]
        local nk = nx .. "," .. ny .. "," .. nz
        if not closed[nk] and passable(nx, ny, nz) then
          local ng = cur.g + (cost and cost(nx, ny, nz) or 1)
          if not g[nk] or ng < g[nk] then
            g[nk] = ng
            parent[nk] = cur.k
            pos[nk] = { x = nx, y = ny, z = nz }
            local hh = h(nx, ny, nz)
            if hh < bestH then best, bestH = nk, hh end
            push(open, { x = nx, y = ny, z = nz, k = nk, g = ng, f = ng + hh })
          end
        end
      end
    end
  end
  local path = {}
  local k = best
  while k ~= sk do
    table.insert(path, 1, pos[k])
    k = parent[k]
  end
  return path, best == gk
end

return AStar
