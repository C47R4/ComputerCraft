-- Is kayit defteri. Yeni bir is eklemek icin:
--   1) jobs/<isim>.lua dosyasini olusturun (asagidaki arayuzle)
--   2) Asagidaki NAMES listesine ekleyin (ve install.lua'daki dosya listesine)
--
-- Is modulu arayuzu:
--   return {
--     name  = "ornek",
--     needs = "drill",        -- (istege bagli) bu yetenegi olan araclara verilir; nil = her arac
--     help  = "ornek <x> ...",
--     internal = true,        -- (istege bagli) terminal "run" ile verilemez
--     parse = function(args, S) return params end,   -- SUNUCUDA: komut argumanlarini parametreye cevirir
--                                                    -- hata icin: return nil, "mesaj"
--     run   = function(ctx, params) ... end,         -- ARACTA: isi yapar (ctx API'si device.lua'da)
--   }
local NAMES = { "goto", "route", "drill", "deploy", "home" }

local J = { list = {} }
for _, n in ipairs(NAMES) do
  local ok, mod = pcall(require, "jobs." .. n)
  if ok then J.list[n] = mod else print("Is yuklenemedi: " .. n .. " (" .. tostring(mod) .. ")") end
end

function J.get(name) return J.list[name] end
function J.names() return NAMES end
return J
