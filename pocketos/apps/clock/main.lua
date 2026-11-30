-- Saat: oyun ici saati buyuk rakamlarla, gunu ve gercek saati gosterir.
-- Ekrana dokununca 24 saat / 12 saat bicimi degisir.
local FONT = {
  ["0"] = { "###", "# #", "# #", "# #", "###" },
  ["1"] = { " # ", "## ", " # ", " # ", "###" },
  ["2"] = { "###", "  #", "###", "#  ", "###" },
  ["3"] = { "###", "  #", "###", "  #", "###" },
  ["4"] = { "# #", "# #", "###", "  #", "  #" },
  ["5"] = { "###", "#  ", "###", "  #", "###" },
  ["6"] = { "###", "#  ", "###", "# #", "###" },
  ["7"] = { "###", "  #", "  #", "  #", "  #" },
  ["8"] = { "###", "# #", "###", "# #", "###" },
  ["9"] = { "###", "# #", "###", "  #", "###" },
  [":"] = { " ", "#", " ", "#", " " },
}

local use24 = true

local function bigWidth(text)
  local w = 0
  for i = 1, #text do w = w + #FONT[text:sub(i, i)][1] + 1 end
  return w - 1
end

local function drawBig(text, x, y, color)
  for i = 1, #text do
    local glyph = FONT[text:sub(i, i)]
    for row = 1, 5 do
      local line = glyph[row]
      for col = 1, #line do
        if line:sub(col, col) == "#" then
          term.setCursorPos(x + col - 1, y + row - 1)
          term.setBackgroundColor(color)
          term.write(" ")
        end
      end
    end
    x = x + #glyph[1] + 1
  end
end

local function centered(y, text, fg)
  local w = term.getSize()
  term.setCursorPos(math.floor((w - #text) / 2) + 1, y)
  term.setTextColor(fg)
  term.setBackgroundColor(colors.black)
  term.write(text)
end

local function draw()
  local w, h = term.getSize()
  term.setBackgroundColor(colors.black)
  term.clear()

  local t = os.time()
  local hour = math.floor(t)
  local min = math.floor((t - hour) * 60)
  local suffix = ""
  if not use24 then
    suffix = hour < 12 and "OO" or "OS"
    hour = hour % 12
    if hour == 0 then hour = 12 end
  end
  local text = string.format("%02d:%02d", hour, min)

  local top = math.floor(h / 2) - 5
  local day = (t >= 6 and t < 18) and colors.yellow or colors.lightBlue
  drawBig(text, math.floor((w - bigWidth(text)) / 2) + 1, top, day)
  if suffix ~= "" then centered(top + 6, suffix, colors.lightGray) end

  centered(top + 8, "Gun " .. os.day(), colors.white)
  centered(top + 10, "Gercek: " .. os.date("%H:%M:%S"), colors.gray)
  centered(h, use24 and "dokun: 12 saat" or "dokun: 24 saat", colors.gray)
end

draw()
local timer = os.startTimer(0.5)
while true do
  local ev, p1 = os.pullEvent()
  if ev == "timer" and p1 == timer then
    draw()
    timer = os.startTimer(0.5)
  elseif ev == "mouse_click" then
    use24 = not use24
    draw()
  end
end
