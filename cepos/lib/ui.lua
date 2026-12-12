-- CepOS: ekran araclari. Her modulde `UI` olarak hazir.
--   UI.text / UI.btn / UI.fillLine / UI.bar / UI.bigBtn : cizim (dugmeler dokunmaya kaydolur)
--   UI.list(anahtar)  : kaydirilabilir satir listesi (dokunma, surukleme, ok tuslari, Enter)
--   UI.form(alanlar)  : yazi / sayi giris kutulari (klavye, yapistirma, imlec)
local U = ...
local UI = { buttons = {}, scroll = {}, cur = nil, active = nil, blink = nil }
UI.W, UI.H = term.getSize()

UI.DARK = {
  [colors.brown] = true, [colors.blue] = true, [colors.purple] = true, [colors.red] = true,
  [colors.black] = true, [colors.gray] = true, [colors.green] = true, [colors.magenta] = true,
}
-- Zemin rengine gore okunur yazi rengi
function UI.ink(bg) return UI.DARK[bg] and colors.white or colors.black end

function UI.hex(c) return string.format("%x", math.floor(math.log(c) / math.log(2) + 0.5)) end

function UI.resize() UI.W, UI.H = term.getSize() end

-- Her cizimden once (kernel cagirir)
function UI.reset()
  UI.buttons, UI.active, UI.blink = {}, nil, nil
  term.setCursorBlink(false)
  term.setBackgroundColor(colors.black)
  term.clear()
end

function UI.text(x, y, s, fg, bg)
  if y < 1 or y > UI.H or x > UI.W then return end
  s = tostring(s)
  if x < 1 then s = s:sub(2 - x); x = 1 end
  s = s:sub(1, UI.W - x + 1)
  term.setCursorPos(x, y)
  term.setTextColor(fg or colors.white)
  term.setBackgroundColor(bg or colors.black)
  term.write(s)
end

-- Dokunma alani. b = { x1, x2, y, y2, fn, hold }
function UI.area(x1, y1, x2, y2, fn, extra)
  local b = { x1 = x1, x2 = math.min(UI.W, x2), y = y1, y2 = y2, fn = fn }
  if extra then for k, v in pairs(extra) do b[k] = v end end
  UI.buttons[#UI.buttons + 1] = b
  return b
end

-- Yazili dugme; donus: dugmeden sonraki sutun
function UI.btn(x, y, label, bg, fg, fn)
  UI.text(x, y, label, fg or colors.black, bg or colors.lightGray)
  UI.area(x, y, x + #label - 1, y, fn)
  return x + #label
end

function UI.fillLine(y, bg) UI.text(1, y, string.rep(" ", UI.W), colors.white, bg or colors.black) end

function UI.bar(x, y, w, frac, col)
  if w < 1 then return end
  frac = math.max(0, math.min(1, frac or 0))
  local n = math.floor(frac * w + 0.5)
  term.setCursorPos(x, y)
  term.setBackgroundColor(col or colors.lime)
  term.write(string.rep(" ", n))
  term.setBackgroundColor(colors.gray)
  term.write(string.rep(" ", w - n))
end

function UI.titleBar(y, s)
  UI.fillLine(y, colors.gray)
  UI.text(1, y, " " .. s, colors.yellow, colors.gray)
end

-- Buyuk dugme: w x h kutu, ortada etiket, altinda (varsa) ipucu
function UI.bigBtn(x, y, w, h, label, hint, bg, fg, fn)
  local ly = y + math.floor((h - 1) / 2)
  if hint and h >= 3 then ly = y + math.floor((h - 2) / 2) end
  for r = y, y + h - 1 do
    local s = (r == ly and label) or (hint and r == ly + 1 and hint) or ""
    UI.text(x, r, U.center(s, w), (r == ly) and (fg or colors.black) or colors.gray, bg)
  end
  return UI.area(x, y, x + w - 1, y + h - 1, fn)
end

function UI.hit(x, y)
  for i = #UI.buttons, 1, -1 do
    local b = UI.buttons[i]
    if y >= b.y and y <= (b.y2 or b.y) and x >= b.x1 and x <= b.x2 then return b end
  end
end

---------------------------------------------------------------- liste
-- Satir: { segs = { {t=,fg=,bg=} | {bar=,w=,col=} }, fn = dokununca, bg = satir zemini }
function UI.T(t, fg, bg) return { t = t, fg = fg, bg = bg } end
function UI.B(frac, w, col) return { bar = frac, w = w, col = col } end

local List = {}
List.__index = List

function UI.list(key) return setmetatable({ key = key, rows = {} }, List) end

function List:row(segs, fn, bg) self.rows[#self.rows + 1] = { segs = segs, fn = fn, bg = bg } end
function List:blank() self:row({}) end
function List:para(s, fg, bg, indent)
  indent = indent or 0
  for _, l in ipairs(U.wrap(s, UI.W - indent)) do self:row({ UI.T(string.rep(" ", indent) .. l, fg) }, nil, bg) end
end
function List:header(s) self:row({ UI.T(U.padr(" " .. s, UI.W), colors.yellow, colors.gray) }) end
function List:button(label, bg, fn) self:row({ UI.T(U.padr(" " .. label, UI.W), UI.ink(bg), bg) }, fn, bg) end

function List:draw(y0, y1)
  UI.active = self
  local h = y1 - y0 + 1
  local maxScroll = math.max(0, #self.rows - h)
  local sc = math.max(0, math.min(UI.scroll[self.key] or 0, maxScroll))
  local cur = UI.cur and UI.cur.key == self.key and UI.cur.i or nil
  if cur then
    cur = math.max(1, math.min(cur, #self.rows))
    UI.cur.i = cur
    if cur <= sc then sc = cur - 1 elseif cur > sc + h then sc = cur - h end
  end
  UI.scroll[self.key] = sc
  for i = 1, h do
    local r = self.rows[sc + i]
    local y = y0 + i - 1
    UI.fillLine(y, r and r.bg or colors.black)
    if r then
      local x = 1
      for _, s in ipairs(r.segs) do
        if s.bar then
          UI.bar(x, y, s.w, s.bar, s.col)
          x = x + s.w
        else
          UI.text(x, y, s.t, s.fg, s.bg or r.bg)
          x = x + #tostring(s.t)
        end
      end
      if cur == sc + i then UI.text(UI.W, y, "<", colors.black, colors.white) end
      if r.fn then UI.area(1, y, UI.W, y, r.fn) end
    end
  end
  if maxScroll > 0 then
    local pos = math.floor(sc / maxScroll * (h - 1) + 0.5)
    UI.text(UI.W, y0 + pos, " ", colors.white, colors.lightGray)
  end
end

function UI.scrollBy(n)
  local l = UI.active
  if not l then return end
  UI.scroll[l.key] = math.max(0, (UI.scroll[l.key] or 0) + n)
end

function UI.moveCursor(d)
  local l = UI.active
  if not l then return end
  local idx = {}
  for i, r in ipairs(l.rows) do if r.fn then idx[#idx + 1] = i end end
  if #idx == 0 then UI.scrollBy(d); return end
  local cur = UI.cur and UI.cur.key == l.key and UI.cur.i
  local nxt
  if not cur then nxt = (d > 0) and idx[1] or idx[#idx]
  elseif d > 0 then
    for _, i in ipairs(idx) do if i > cur then nxt = i; break end end
  else
    for j = #idx, 1, -1 do if idx[j] < cur then nxt = idx[j]; break end end
  end
  if nxt then UI.cur = { key = l.key, i = nxt } end
end

function UI.activate()
  local l = UI.active
  local cur = l and UI.cur and UI.cur.key == l.key and UI.cur.i
  local r = cur and l.rows[cur]
  if r and r.fn then r.fn(); return true end
  return false
end

-- Listenin varsayilan tuslari; islendiyse true
function UI.listKey(k)
  if not UI.active then return false end
  if k == keys.up then UI.moveCursor(-1)
  elseif k == keys.down then UI.moveCursor(1)
  elseif k == keys.pageUp then UI.scrollBy(-(UI.H - 3))
  elseif k == keys.pageDown then UI.scrollBy(UI.H - 3)
  elseif k == keys.enter or k == keys.numPadEnter then return UI.activate()
  else return false end
  return true
end

---------------------------------------------------------------- form (giris kutulari)
-- alanlar: { { id = "name", kind = "text" | "int", max = 16, value = "" }, ... }
-- Klavye: yaz, Backspace sil, Enter/Tab/asagi sonraki, yukari onceki; son alanda Enter = "submit".
local Form = {}
Form.__index = Form

function UI.form(fields)
  local f = setmetatable({ fields = fields, focus = 1, byId = {} }, Form)
  for i, fd in ipairs(fields) do
    fd.value = tostring(fd.value or "")
    f.byId[fd.id] = i
  end
  return f
end

function Form:get(id) return self.fields[self.byId[id]].value end
function Form:set(id, v) self.fields[self.byId[id]].value = tostring(v) end
function Form:focusOn(id) self.focus = self.byId[id] or self.focus end
function Form:focused() return self.fields[self.focus].id end

function Form:type(c)
  local fd = self.fields[self.focus]
  local v = fd.value
  if fd.kind == "int" then
    if c == "-" then fd.value = v:sub(1, 1) == "-" and v:sub(2) or ("-" .. v)   -- isareti cevir
    elseif c:match("^%d$") and #v < (fd.max or 9) then fd.value = v .. c end
  elseif #v < (fd.max or 32) and c:match("^[%w%p ]$") then
    fd.value = v .. c
  end
end

function Form:paste(s) for c in tostring(s):gmatch(".") do self:type(c) end end

-- islendiyse true; son alanda Enter: "submit"
function Form:key(k)
  local n = #self.fields
  if k == keys.backspace then
    local fd = self.fields[self.focus]
    fd.value = fd.value:sub(1, -2)
  elseif k == keys.enter or k == keys.numPadEnter then
    if self.focus == n then return "submit" end
    self.focus = self.focus + 1
  elseif k == keys.tab or k == keys.down then self.focus = self.focus % n + 1
  elseif k == keys.up then self.focus = (self.focus - 2) % n + 1
  else return false end
  return true
end

-- Tam sayi alani gecerli mi
function Form:int(id)
  local v = self:get(id)
  if v:match("^%-?%d+$") then return tonumber(v) end
end

function Form:draw(id, x, y, w)
  local i = self.byId[id]
  local fd = self.fields[i]
  local focused = self.focus == i
  local v = fd.value
  local shown = #v >= w and v:sub(#v - w + 2) or v
  UI.text(x, y, U.padr(shown, w), colors.black, focused and colors.white or colors.lightGray)
  UI.area(x, y, x + w - 1, y, function() self.focus = i end)
  if focused then UI.blink = { x = x + #shown, y = y } end
end

-- Cizimin sonunda (kernel cagirir): odakli kutuda yanip sonen imlec
function UI.finish()
  local b = UI.blink
  if b and b.x <= UI.W then
    term.setCursorPos(b.x, b.y)
    term.setTextColor(colors.black)
    term.setCursorBlink(true)
  end
end

return UI
