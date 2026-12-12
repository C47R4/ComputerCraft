-- Ag servisi: modemleri acar, rednet mesajlarini protokole gore abonelere dagitir.
--   net.modem                     : modem var mi
--   net.on(protokol, fn(gonderen, mesaj)) : abone ol (fn true donerse ekran yenilenir)
--   net.send(id, mesaj, protokol) / net.broadcast(mesaj, protokol)
local N = { title = "Ag (modem)", modem = false, subs = {} }

local function openModems()
  local any = false
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.getType(n) == "modem" then
      if not rednet.isOpen(n) then rednet.open(n) end
      any = true
    end
  end
  return any
end

function N.start() N.modem = openModems() end

function N.on(proto, fn)
  N.subs[proto] = N.subs[proto] or {}
  table.insert(N.subs[proto], fn)
end

function N.send(id, msg, proto)
  if not N.modem then return false end
  rednet.send(id, msg, proto)
  return true
end

function N.broadcast(msg, proto)
  if not N.modem then return false end
  rednet.broadcast(msg, proto)
  return true
end

function N.event(ev)
  local e = ev[1]
  if e == "rednet_message" then
    for _, fn in ipairs(N.subs[ev[4]] or {}) do
      local ok, res = pcall(fn, ev[2], ev[3])
      if not ok then OS.log("ag " .. tostring(ev[4]) .. ": " .. tostring(res), true)
      elseif res then OS.redraw() end
    end
  elseif e == "peripheral" or e == "peripheral_detach" then
    local was = N.modem
    N.modem = openModems()
    if was ~= N.modem then OS.emit("modem", N.modem); OS.redraw() end
  end
end

function N.status()
  if N.modem then return "modem acik", colors.lime end
  return "MODEM YOK", colors.red
end

return N
