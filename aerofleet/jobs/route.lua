-- Rota takibi: duraklardan sirayla gecer, her durakta eylemlerini yapar.
--
-- Durak eylemleri (route add ile virgulle ayrilarak):
--   wait <sn>                       bekle
--   load   [doluluk] [kanal] [sn]   kanali ac, kargo dolulugu >= doluluk olana kadar bekle (vars. 0.95, "load")
--   unload [doluluk] [kanal] [sn]   kanali ac, kargo dolulugu <= doluluk olana kadar bekle (vars. 0.02, "unload")
--   refuel [kanal]                  yakit dolana kadar bekle (vars. kanal "refuel")
--   set <kanal> <deger>             bir kanali ayarla (ornegin merdiveni ac/kapa)
-- Arac kanala sahip degilse sadece doluluk sartini bekler (istasyon tarafindan yukleme icin).
local M = {
  name = "route",
  help = "route <rota> [tur]   - rotayi takip et (tur: 0 = sonsuz, dongusel rotalarda varsayilan)",
}

function M.parseActions(tokens)
  local acts, cur = {}, {}
  local function flush()
    if #cur == 0 then return true end
    local k = cur[1]
    local a
    if k == "wait" then a = { type = "wait", time = tonumber(cur[2]) or 5 }
    elseif k == "load" then
      a = { type = "load", fill = tonumber(cur[2]) or 0.95, channel = cur[3] or "load", timeout = tonumber(cur[4]) or 600 }
    elseif k == "unload" then
      a = { type = "unload", fill = tonumber(cur[2]) or 0.02, channel = cur[3] or "unload", timeout = tonumber(cur[4]) or 600 }
    elseif k == "refuel" then a = { type = "refuel", channel = cur[2] or "refuel", timeout = 600 }
    elseif k == "set" then
      if not cur[2] then return nil, "set <kanal> <deger>" end
      a = { type = "set", channel = cur[2], value = tonumber(cur[3]) or 1 }
    else return nil, "bilinmeyen eylem: " .. k end
    acts[#acts + 1] = a
    cur = {}
    return true
  end
  for _, t in ipairs(tokens) do
    if t == "," then
      local ok, e = flush(); if not ok then return nil, e end
    else
      local a, b = t:match("^(.-),$")
      if a then
        if a ~= "" then cur[#cur + 1] = a end
        local ok, e = flush(); if not ok then return nil, e end
      else cur[#cur + 1] = t end
    end
  end
  local ok, e = flush(); if not ok then return nil, e end
  return acts
end

function M.describeAction(a)
  if a.type == "wait" then return "wait " .. a.time end
  if a.type == "load" or a.type == "unload" then return a.type .. " " .. a.fill .. " " .. a.channel end
  if a.type == "refuel" then return "refuel " .. a.channel end
  if a.type == "set" then return "set " .. a.channel .. " " .. a.value end
  return a.type
end

function M.parse(args, S)
  local r = S.routes[args[1] or ""]
  if not r then return nil, "rota yok: " .. tostring(args[1]) end
  if #r.legs == 0 then return nil, "rota bos" end
  local legs = {}
  for i, leg in ipairs(r.legs) do
    local st = S.stops[leg.stop]
    if not st then return nil, "rotadaki durak silinmis: " .. leg.stop end
    local p = { x = st.x, y = st.y, z = st.z, heading = st.heading, name = leg.stop }
    legs[i] = { target = p, actions = leg.actions or {} }
  end
  local laps = tonumber(args[2])
  if laps == nil then laps = r.loop and 0 or 1 end
  return { route = args[1], legs = legs, laps = laps }
end

function M.run(ctx, p)
  local st = ctx.state
  st.lap = st.lap or 1
  st.leg = st.leg or 1
  while p.laps == 0 or st.lap <= p.laps do
    while st.leg <= #p.legs do
      local leg = p.legs[st.leg]
      ctx.ensureFuel()
      ctx.status(string.format("%s tur %d: -> %s", p.route, st.lap, leg.target.name))
      ctx.flyTo(leg.target, { heading = leg.target.heading })
      ctx.status(string.format("%s tur %d: %s duraginda", p.route, st.lap, leg.target.name))
      ctx.doActions(leg.target, leg.actions)
      st.leg = st.leg + 1
      ctx.save()
    end
    st.leg = 1
    st.lap = st.lap + 1
    ctx.save()
  end
end

return M
