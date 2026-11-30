-- Konuma gitme: bir duraga ya da koordinata gider, orada askida bekler.
return {
  name = "goto",
  help = "goto <durak | x y z> [yon]   - konuma git",
  parse = function(args, S)
    local p, i = S.point(args, 1)
    if not p then return nil, i end
    if args[i] then p.heading = tonumber(args[i]) end
    return { target = p }
  end,
  run = function(ctx, p)
    ctx.status("gidiyor " .. (p.target.name or ctx.fmt(p.target)))
    ctx.flyTo(p.target, { heading = p.target.heading })
    ctx.status("vardi")
  end,
}
