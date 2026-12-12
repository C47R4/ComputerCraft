-- Depo servisi: storage_server.lua'lara doluluk sorar ("storage_data_ping").
--   storage.refresh(), storage.replies[id] = { {name, value}, ... }, storage.sentAt
local PROTO = "storage_data_ping"
local S = { title = "Depo", replies = {}, sentAt = 0 }

function S.start()
  OS.svc.net.on(PROTO, function(sender, msg)
    if type(msg) ~= "table" then return false end
    local list = {}
    for _, st in ipairs(msg) do
      if type(st) == "table" then list[#list + 1] = st end
    end
    S.replies[sender] = list
    return OS.fg() == "depo"
  end)
end

function S.refresh()
  S.replies, S.sentAt = {}, U.now()
  OS.svc.net.broadcast("ping", PROTO)
end

function S.status()
  local n = 0
  for _ in pairs(S.replies) do n = n + 1 end
  if S.sentAt == 0 then return "sorulmadi", colors.lightGray end
  return n .. " sunucu", n > 0 and colors.lime or colors.orange
end

return S
