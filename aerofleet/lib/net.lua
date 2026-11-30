-- rednet sarmalayici
local cfg = require("lib.config")

local N = {}

function N.open()
  local opened = false
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.getType(name) == "modem" then
      local m = peripheral.wrap(name)
      if m.isWireless and m.isWireless() then rednet.open(name); opened = true end
    end
  end
  if not opened then
    local m = peripheral.find("modem")
    if not m then error("Modem bulunamadi! Kablosuz/Ender modem takin.", 0) end
    rednet.open(peripheral.getName(m))
  end
end

function N.host(name) rednet.host(cfg.protocol, name) end
function N.lookup(name) return rednet.lookup(cfg.protocol, name) end
function N.send(id, msg) rednet.send(id, msg, cfg.protocol) end
function N.broadcast(msg) rednet.broadcast(msg, cfg.protocol) end
function N.receive(timeout) return rednet.receive(cfg.protocol, timeout) end

return N
