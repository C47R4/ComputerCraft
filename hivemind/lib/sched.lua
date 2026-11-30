-- Basit coroutine zamanlayici (calisirken yeni gorev eklenebilir)
local S = { tasks = {}, stopped = false }

function S.spawn(fn, name)
  local t = { co = coroutine.create(fn), name = name or "task", filter = nil }
  S.tasks[#S.tasks + 1] = t
  os.queueEvent("hm_spawn")
  return t
end

function S.stop()
  S.stopped = true
  os.queueEvent("hm_stop")
end

local function resume(t, ev)
  local ok, f = coroutine.resume(t.co, table.unpack(ev, 1, ev.n))
  if not ok then
    t.dead = true
    printError("[" .. t.name .. "] " .. tostring(f))
  elseif coroutine.status(t.co) == "dead" then
    t.dead = true
  else
    t.filter = f
  end
end

function S.run()
  local ev = { n = 0 }
  while not S.stopped do
    local list = {}
    for i, t in ipairs(S.tasks) do list[i] = t end
    for _, t in ipairs(list) do
      if not t.dead and (t.filter == nil or t.filter == ev[1]) then resume(t, ev) end
    end
    for i = #S.tasks, 1, -1 do
      if S.tasks[i].dead then table.remove(S.tasks, i) end
    end
    if S.stopped then break end
    ev = table.pack(os.pullEventRaw())
    if ev[1] == "terminate" then break end
  end
end

return S
