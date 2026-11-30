-- Eve donus (recall). Sunucu tarafindan verilir.
return {
  name = "home",
  internal = true,
  run = function(ctx, p)
    local home = (p and p.target) or ctx.home
    if not home then error("ev duragi tanimli degil", 0) end
    ctx.status("eve donuyor")
    ctx.flyTo(home, { heading = home.heading })
    ctx.status("evde")
  end,
}
