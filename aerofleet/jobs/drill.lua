-- Kazi: bir alani izgara halinde kazar.
-- Her hucrede ust yukseklikte durur, matkap kanalini acar, alt yukseklige kadar yavasca alcalir,
-- geri yukselir ve sonraki hucreye gecer (yilan deseni). Kargo dolunca depo duragina gidip bosaltir,
-- kaldigi hucreden devam eder.
return {
  name = "drill",
  needs = "drill",
  help = "drill <x1> <z1> <x2> <z2> <ustY> <altY> [depo] [aralik]   - alani kaz",
  parse = function(args, S)
    local n = {}
    for i = 1, 6 do
      n[i] = tonumber(args[i])
      if not n[i] then return nil, "kullanim: drill <x1> <z1> <x2> <z2> <ustY> <altY> [depo] [aralik]" end
    end
    local p = {
      x1 = math.min(n[1], n[3]), x2 = math.max(n[1], n[3]),
      z1 = math.min(n[2], n[4]), z2 = math.max(n[2], n[4]),
      topY = math.max(n[5], n[6]), bottomY = math.min(n[5], n[6]),
      spacing = 3,
    }
    local i = 7
    if args[i] and not tonumber(args[i]) then
      local st = S.stops[args[i]]
      if not st then return nil, "durak yok: " .. args[i] end
      p.depot = { x = st.x, y = st.y, z = st.z, heading = st.heading, name = args[i], actions = st.actions }
      i = i + 1
    end
    if tonumber(args[i]) then p.spacing = math.max(1, tonumber(args[i])) end
    return p
  end,
  run = function(ctx, p)
    local vc = ctx.vehicle.drill or {}
    local channel = vc.channel or "drill"
    local cargoMax = vc.cargoMax or 0.9
    local descend = vc.descendSpeed or 0.6
    local stall = vc.stallTime or 8
    local st = ctx.state

    -- hucreler (yilan deseni)
    local cells = {}
    local row = 0
    for z = p.z1, p.z2, p.spacing do
      local xs = {}
      for x = p.x1, p.x2, p.spacing do xs[#xs + 1] = x end
      if row % 2 == 1 then
        for a = 1, math.floor(#xs / 2) do xs[a], xs[#xs + 1 - a] = xs[#xs + 1 - a], xs[a] end
      end
      for _, x in ipairs(xs) do cells[#cells + 1] = { x = x + 0.5, z = z + 0.5 } end
      row = row + 1
    end
    st.cell = st.cell or 1

    local function unload()
      if not p.depot then
        ctx.log("kargo dolu ve depo yok, bekleniyor")
        ctx.status("kargo dolu, depo yok")
        ctx.hold(ctx.pos(), function() return (ctx.level("cargo") or 0) < cargoMax end)
        return
      end
      ctx.channel(channel, 0)
      ctx.status("depoya gidiyor")
      ctx.flyTo({ x = ctx.pos().x, y = p.topY + 2, z = ctx.pos().z }, { cruise = false })
      ctx.flyTo(p.depot, { heading = p.depot.heading })
      ctx.doActions(p.depot, p.depot.actions or { { type = "unload", fill = 0.02, channel = "unload", timeout = 600 } })
    end

    while st.cell <= #cells do
      local c = cells[st.cell]
      ctx.ensureFuel()
      if (ctx.level("cargo") or 0) >= cargoMax then unload() end
      ctx.status(string.format("hucre %d/%d", st.cell, #cells))
      local top = { x = c.x, y = p.topY, z = c.z }
      local pos = ctx.pos()
      if pos and pos.y < p.topY - 1 then
        ctx.flyTo({ x = pos.x, y = p.topY, z = pos.z }, { cruise = false, pass = true })
      end
      ctx.flyTo(top, { cruise = false, tol = math.max(1, p.spacing / 2) })
      ctx.channel(channel, 1)
      -- alcal
      local full = false
      local lowest, lastProgress = ctx.pos().y, ctx.time()
      ctx.hold(top, function()
        local q = ctx.pos()
        if q.y < lowest - 0.3 then lowest, lastProgress = q.y, ctx.time() end
        if (ctx.level("cargo") or 0) >= cargoMax then full = true; return true end
        if q.y <= p.bottomY + 0.5 then return true end
        if ctx.time() - lastProgress > stall then ctx.log("hucre " .. st.cell .. ": ilerleme yok, geciliyor"); return true end
        return false
      end, nil, { dynamic = function(t) t.y = math.max(p.bottomY, lowest - 1.5) end, maxClimb = descend })
      -- yuksel (yatay konum onemli degil)
      local q = ctx.pos()
      ctx.flyTo({ x = q.x, y = p.topY, z = q.z }, { cruise = false, pass = true, tolY = 1.5 })
      ctx.channel(channel, 0)
      if full then unload()
      else
        st.cell = st.cell + 1
        ctx.save()
      end
    end
    if p.depot and (ctx.level("cargo") or 0) > 0.05 then unload() end
  end,
}
