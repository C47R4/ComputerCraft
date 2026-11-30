-- Alet acma: konuma gider, bir kanali acar (merdiven, kopru, vinc...), sure dolana ya da is iptal
-- edilene kadar konumu korur, sonra kanali kapatir.
return {
  name = "deploy",
  needs = "deploy",
  help = "deploy <durak | x y z> [kanal] [sn]   - konumda aleti ac (sn yoksa iptal edilene kadar)",
  parse = function(args, S)
    local p, i = S.point(args, 1)
    if not p then return nil, i end
    local params = { target = p, channel = "ladder" }
    if args[i] and not tonumber(args[i]) then params.channel = args[i]; i = i + 1 end
    params.duration = tonumber(args[i])
    return params
  end,
  run = function(ctx, p)
    ctx.status("gidiyor " .. (p.target.name or ctx.fmt(p.target)))
    ctx.flyTo(p.target, { heading = p.target.heading })
    ctx.onCleanup(function() ctx.channel(p.channel, 0) end)
    ctx.channel(p.channel, 1)
    ctx.status(p.channel .. " acik" .. (p.duration and (" (" .. p.duration .. " sn)") or " (iptale kadar)"))
    local t0 = ctx.time()
    ctx.hold(p.target, function() return p.duration ~= nil and ctx.time() - t0 >= p.duration end)
    ctx.channel(p.channel, 0)
    ctx.hold(p.target, nil, (ctx.vehicle.deployDelay or 2))
  end,
}
