-- Cogalma icin tarifler ve uretim planlayici (karakol sunucusu kullanir).
-- Saf Lua: baska modul gerektirmez.
--
-- Bir kazici turtle (elmas kazma + modem):
--   turtle       = 7 demir kulcesi + bilgisayar + sandik
--   bilgisayar   = 7 tas + redstone + cam panel
--   sandik       = 8 kalas          kalas = kutuk (4 tane)
--   elmas kazma  = 3 elmas + 2 cubuk  cubuk = 2 kalas (4 tane)
--   ender modem  = 8 altin kulcesi + ender gozu   (kablosuz: 8 tas + ender incisi)
--   cam panel    = 6 cam (16 tane)
--   son adim     = [kazma][turtle][modem] yan yana -> kazici turtle
-- Eritilenler: ham demir -> demir kulcesi, ham altin -> altin kulcesi, kirik tas -> tas, kum -> cam
local R = {}

local MC, CC = "minecraft:", "computercraft:"

R.TAGS = { ["#log"] = "_log$", ["#planks"] = "_planks$" }

-- want: tam isim ya da etiket (#log), name: gercek esya adi
function R.matches(want, name)
  if want == name then return true end
  local pat = R.TAGS[want]
  return pat ~= nil and name:find(pat) ~= nil
end

-- grid: 1..9 satir satir (nil = bos). n: bir uretimde cikan adet
local P, S, I, D, ST = "#planks", MC .. "stone", MC .. "iron_ingot", MC .. "diamond", MC .. "stick"
local GL, GO = MC .. "glass", MC .. "gold_ingot"
R.RECIPES = {
  ["#planks"] = { n = 4, grid = { "#log" } },
  [MC .. "stick"] = { n = 4, grid = { P, nil, nil, P } },
  [MC .. "chest"] = { n = 1, grid = { P, P, P, P, nil, P, P, P, P } },
  [MC .. "glass_pane"] = { n = 16, grid = { GL, GL, GL, GL, GL, GL } },
  [CC .. "computer_normal"] = { n = 1, grid = { S, S, S, S, MC .. "redstone", S, S, MC .. "glass_pane", S } },
  [CC .. "turtle_normal"] = { n = 1, grid = { I, I, I, I, CC .. "computer_normal", I, I, MC .. "chest", I } },
  [MC .. "diamond_pickaxe"] = { n = 1, grid = { D, D, D, nil, ST, nil, nil, ST, nil } },
  [CC .. "wireless_modem_normal"] = { n = 1, grid = { S, S, S, S, MC .. "ender_pearl", S, S, S, S } },
  [CC .. "wireless_modem_advanced"] = { n = 1, grid = { GO, GO, GO, GO, MC .. "ender_eye", GO, GO, GO, GO } },
}

R.MODEMS = { ender = CC .. "wireless_modem_advanced", wireless = CC .. "wireless_modem_normal" }

-- Son adim: kazma solda, turtle ortada, modem sagda
R.FINAL = "hivemind:mining_turtle"
function R.finalRecipe(modem)
  return { n = 1, final = true, grid = { MC .. "diamond_pickaxe", CC .. "turtle_normal", R.MODEMS[modem] or R.MODEMS.ender } }
end

function R.recipe(item, modem)
  if item == R.FINAL then return R.finalRecipe(modem) end
  return R.RECIPES[item]
end

-- Eritme: urun -> ham madde
R.SMELT = {
  [MC .. "iron_ingot"] = MC .. "raw_iron",
  [MC .. "gold_ingot"] = MC .. "raw_gold",
  [MC .. "stone"] = MC .. "cobblestone",
  [MC .. "glass"] = MC .. "sand",
}
R.SMELT_INPUT = {}
for out, input in pairs(R.SMELT) do R.SMELT_INPUT[input] = out end

-- Atolyede tutulacak malzemeler ve hedef miktarlar (2 turtle'lik pay)
R.STOCK = {
  { want = MC .. "raw_iron", n = 16 }, { want = MC .. "iron_ingot", n = 16 },
  { want = MC .. "raw_gold", n = 18 }, { want = MC .. "gold_ingot", n = 18 },
  { want = MC .. "diamond", n = 6 }, { want = MC .. "redstone", n = 4 },
  { want = MC .. "cobblestone", n = 32 }, { want = MC .. "stone", n = 32 },
  { want = MC .. "sand", n = 12 }, { want = MC .. "glass", n = 12 },
  { want = "#log", n = 8 }, { want = "#planks", n = 24 },
  { want = MC .. "ender_eye", n = 2 }, { want = MC .. "ender_pearl", n = 2 },
  { want = MC .. "stick", n = 8 }, { want = MC .. "glass_pane", n = 16 },
  { want = MC .. "chest", n = 2 }, { want = CC .. "computer_normal", n = 2 },
  { want = CC .. "turtle_normal", n = 2 }, { want = MC .. "diamond_pickaxe", n = 2 },
  { want = CC .. "wireless_modem_advanced", n = 2 }, { want = CC .. "wireless_modem_normal", n = 2 },
}

function R.stockTarget(name)
  for _, s in ipairs(R.STOCK) do
    if R.matches(s.want, name) then return s.n, s.want end
  end
  return nil
end

-- Uretim plani. stock: { [esya adi] = adet }
-- Donus: steps {{item, times}} (asagidan yukari sirali), missing {[esya]=adet}, smelt {[urun]=adet}
function R.plan(target, stock, modem)
  local s = {}
  for k, v in pairs(stock) do s[k] = v end
  local steps, missing, smelt = {}, {}, {}

  local function take(item, n)
    local got = 0
    for name, c in pairs(s) do
      if c > 0 and R.matches(item, name) then
        local t = math.min(c, n - got)
        s[name] = c - t
        got = got + t
        if got >= n then break end
      end
    end
    return got
  end

  local function need(item, n, depth)
    if n <= 0 then return end
    local rem = n - take(item, n)
    if rem <= 0 then return end
    local r = R.recipe(item, modem)
    if r and depth < 12 then
      local times = math.ceil(rem / r.n)
      local counts = {}
      for i = 1, 9 do
        local g = r.grid[i]
        if g then counts[g] = (counts[g] or 0) + 1 end
      end
      for g, c in pairs(counts) do need(g, c * times, depth + 1) end
      steps[#steps + 1] = { item = item, times = times }
      local surplus = times * r.n - rem
      if surplus > 0 then s[item] = (s[item] or 0) + surplus end
    elseif R.SMELT[item] then
      smelt[item] = (smelt[item] or 0) + rem
      local raw = R.SMELT[item]
      local have = take(raw, rem)
      if have < rem then missing[raw] = (missing[raw] or 0) + (rem - have) end
    else
      missing[item] = (missing[item] or 0) + rem
    end
  end

  need(target, 1, 0)
  return steps, missing, smelt
end

-- Crafter turtle'da izgara hucresi -> turtle slotu
R.GRID_SLOT = { 1, 2, 3, 5, 6, 7, 9, 10, 11 }

function R.short(name) return (tostring(name):gsub("^minecraft:", ""):gsub("^computercraft:", "cc:")) end

return R
