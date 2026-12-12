-- CepOS acilisi (/startup.lua bunu calistirir). Cekirdegi yukler ve calistirir; cekirdek
-- coker ise hatayi gosterir ve /cepos/hata.log'a yazar.
local root = fs.getDir(shell.getRunningProgram())

local function panic(err)
  pcall(function()
    local f = fs.open(fs.combine(root, "hata.log"), "a")
    if f then f.writeLine("[COKME] " .. tostring(err)); f.close() end
  end)
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  term.setTextColor(colors.red)
  print("CepOS coktu:")
  term.setTextColor(colors.white)
  print(tostring(err))
  print("")
  term.setTextColor(colors.lightGray)
  print("Enter: yeniden baslat")
  print("Baska tus: CraftOS kabugu")
  local _, k = os.pullEvent("key")
  if k == keys.enter then os.reboot() end
end

local f = fs.open(fs.combine(root, "kernel.lua"), "r")
if not f then return panic("kernel.lua bulunamadi (" .. root .. ")") end
local src = f.readAll()
f.close()
local kernel, err = load(src, "@kernel.lua", "t", _ENV)
if not kernel then return panic(err) end

local ok, OS = pcall(kernel, root)
if ok then ok, err = pcall(OS.run) else err = OS end

term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
if not ok then panic(err) else print("CepOS kapandi. Tekrar acmak icin: /cepos/boot.lua") end
