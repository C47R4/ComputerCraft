-- Saat servisi: oyun ici saat ve gun.
--   clock.time() (0-24 ondalik), clock.day(), clock.night(), clock.text() -> "14:35"
local C = { title = "Saat" }

function C.time() return os.time("ingame") end
function C.day() return os.day("ingame") end
-- Yaklasik canavar dogma saatleri
function C.night() local t = C.time(); return t >= 19 or t < 5 end
function C.text() return textutils.formatTime(C.time(), true) end

function C.status() return C.text() .. " gun " .. C.day() .. (C.night() and " gece" or ""), colors.lightGray end

return C
