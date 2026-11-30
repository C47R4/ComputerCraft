-- Peripheral kesif araci: bagli tum peripheral'lari, tiplerini ve metodlarini listeler.
-- Create: Avionics gibi eklentilerin metod isimlerini bulup vehicle.lua'ya "call" kanali olarak yazmak icin.
-- Kullanim: probe            (hepsi)
--           probe <isim>     (tek peripheral, metodlar tam liste)
--           probe <isim> <metod> [arg...]   (metodu cagir, sonucu yazdir)
local args = { ... }
local function show(name, full)
  local types = { peripheral.getType(name) }
  print(name .. "  [" .. table.concat(types, ", ") .. "]")
  local m = peripheral.getMethods(name) or {}
  table.sort(m)
  if full then for _, x in ipairs(m) do print("  " .. x) end
  else print("  " .. table.concat(m, " "):sub(1, 200)) end
end

if args[1] and args[2] then
  local p = peripheral.wrap(args[1])
  local a = {}
  for i = 3, #args do a[#a + 1] = tonumber(args[i]) or (args[i] == "true" and true) or (args[i] == "false" and false) or args[i] end
  local r = table.pack(pcall(p[args[2]], table.unpack(a)))
  for i = 1, r.n do print(i - 1, textutils.serialize(r[i])) end
elseif args[1] then
  show(args[1], true)
else
  for _, n in ipairs(peripheral.getNames()) do show(n, false) end
end
