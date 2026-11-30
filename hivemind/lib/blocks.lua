-- Blok listeleri: turtle'larin neyi kazip neyi tutacagi.
--
--   focus : onemli bloklar. Gorulunce damara kol gonderilir, esyalari asla atilmaz.
--   good  : "olsa iyi olur". Kazilirsa tutulur, sadece envanter TAMAMEN doluysa atilir.
--   (hicbiri) : yakit haric, envantere girdigi anda yere atilir.
--
-- Isimler "minecraft:" olmadan yazilabilir. "*" joker karakterdir: "*iron_ore" hem
-- iron_ore hem deepslate_iron_ore ile eslesir. Modlu bloklar "mod:isim" seklinde yazilir.
--
-- Esya siniflandirmasi: kirilan blok bilindigi icin dusen esya tahmin edilir
-- (yerlesik tablo + turtle'in ogrendigi eslesmeler). Ornek: diamond_ore -> diamond.
local B = {
  entries = {},     -- { name, list, sym, color }
  cache = {},
  itemCache = {},
  learned = {},     -- blok -> dusen esya (turtle'in gozlemledigi)
  learnedDirty = false,
}

B.DEFAULT_SYM = " "
B.DEFAULT_COLOR = colors.white
B.SYMBOLS = { " ", "*", "o", "O", "#", "+", "x", "X", "%", "$", "&", "=", "^", "!", "?", ":", "." }
B.COLOR_NAMES = { "white", "orange", "magenta", "lightBlue", "yellow", "lime", "pink", "gray",
  "lightGray", "cyan", "purple", "blue", "brown", "green", "red", "black" }

local RANK = { focus = 3, good = 2 }

local BUILTIN = {
  stone = "cobblestone", deepslate = "cobbled_deepslate", grass_block = "dirt",
  nether_gold_ore = "gold_nugget", nether_quartz_ore = "quartz", ancient_debris = "ancient_debris",
}
for base, item in pairs({ coal = "coal", iron = "raw_iron", gold = "raw_gold", copper = "raw_copper",
  redstone = "redstone", lapis = "lapis_lazuli", diamond = "diamond", emerald = "emerald" }) do
  BUILTIN[base .. "_ore"] = item
  BUILTIN["deepslate_" .. base .. "_ore"] = item
end

function B.norm(n)
  n = tostring(n or ""):lower():gsub("%s+", "")
  return (n:gsub("^minecraft:", ""))
end

local function compile(g)
  local p = g:gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", ".*")
  return "^" .. p .. "$"
end

function B.colorName(c)
  for _, n in ipairs(B.COLOR_NAMES) do if colors[n] == c then return n end end
  return tostring(c)
end

function B.rebuild()
  for _, e in ipairs(B.entries) do e.pat = compile(e.name) end
  B.cache, B.itemCache = {}, {}
end

-- Blok/esya adina uyan girdi (focus once gelir)
function B.find(name)
  local n = B.norm(name)
  local c = B.cache[n]
  if c ~= nil then return c or nil end
  local best
  for _, e in ipairs(B.entries) do
    if n:find(e.pat) then
      if e.list == "focus" then best = e; break end
      best = best or e
    end
  end
  B.cache[n] = best or false
  return best
end

function B.classOf(name)
  local e = B.find(name)
  return e and e.list or nil
end

function B.isFocus(name) return name ~= nil and B.classOf(name) == "focus" end

-- Esyanin tasima kotasi (good listesindeki girdinin `keep` alani). Yoksa nil = sinirsiz.
function B.keepOf(item)
  local e = B.find(item)
  return e and e.list == "good" and e.keep or nil
end

function B.dropOf(block)
  block = B.norm(block)
  return B.learned[block] or BUILTIN[block] or block
end

function B.learn(block, item)
  block, item = B.norm(block), B.norm(item)
  if (B.learned[block] or BUILTIN[block] or block) ~= item then
    B.learned[block] = item
    B.itemCache = {}
    B.learnedDirty = true
  end
end

-- Bir esyanin sinifi: "focus" | "good" | "junk"
function B.itemClass(item)
  local n = B.norm(item)
  local c = B.itemCache[n]
  if c then return c end
  local best = B.classOf(n)
  local function consider(block, it)
    if it == n then
      local cl = B.classOf(block)
      if cl and (not best or RANK[cl] > RANK[best]) then best = cl end
    end
  end
  for b, it in pairs(BUILTIN) do consider(b, it) end
  for b, it in pairs(B.learned) do consider(b, it) end
  c = best or "junk"
  B.itemCache[n] = c
  return c
end

---------------------------------------------------------------- duzenleme
function B.get(name)
  name = B.norm(name)
  for i, e in ipairs(B.entries) do if e.name == name then return e, i end end
  return nil
end

function B.add(name, list, sym, color, keep, auto)
  name = B.norm(name)
  if name == "" then return nil, "blok adi bos" end
  if list ~= "focus" and list ~= "good" then return nil, "liste: focus veya good" end
  local e = B.get(name)
  if e then
    e.list = list
    if sym then e.sym = sym end
    if color then e.color = color end
    if keep ~= nil then e.keep = keep end
  else
    e = { name = name, list = list, sym = sym or B.DEFAULT_SYM, color = color or B.DEFAULT_COLOR, keep = keep, auto = auto }
    B.entries[#B.entries + 1] = e
  end
  B.rebuild()
  return e
end

function B.remove(name)
  local _, i = B.get(name)
  if not i then return false end
  table.remove(B.entries, i)
  B.rebuild()
  return true
end

function B.defaults()
  B.entries = {}
  local function add(n, l, c) B.entries[#B.entries + 1] = { name = n, list = l, sym = "*", color = c } end
  add("*diamond_ore", "focus", colors.lightBlue)
  add("*emerald_ore", "focus", colors.lime)
  add("*gold_ore", "focus", colors.yellow)
  add("*iron_ore", "focus", colors.pink)
  add("*redstone_ore", "focus", colors.red)
  add("*lapis_ore", "focus", colors.blue)
  add("*coal_ore", "focus", colors.brown)
  add("ancient_debris", "focus", colors.purple)
  add("nether_quartz_ore", "focus", colors.white)
  add("*copper_ore", "good", colors.orange)
  B.rebuild()
end

function B.export()
  local r = {}
  for i, e in ipairs(B.entries) do r[i] = { name = e.name, list = e.list, sym = e.sym, color = e.color, keep = e.keep, auto = e.auto } end
  return r
end

function B.import(list)
  if type(list) ~= "table" then return end
  B.entries = {}
  for _, e in ipairs(list) do
    if e.name and (e.list == "focus" or e.list == "good") then
      B.entries[#B.entries + 1] = { name = B.norm(e.name), list = e.list, sym = e.sym or B.DEFAULT_SYM,
        color = e.color or B.DEFAULT_COLOR, keep = e.keep, auto = e.auto }
    end
  end
  B.rebuild()
end

function B.saveFile(path, data)
  local f = fs.open(path, "w")
  if f then f.write(textutils.serialize(data)); f.close() end
end

function B.loadFile(path)
  if not fs.exists(path) then return nil end
  local f = fs.open(path, "r")
  local d = textutils.unserialize(f.readAll())
  f.close()
  return d
end

B.defaults()
return B
