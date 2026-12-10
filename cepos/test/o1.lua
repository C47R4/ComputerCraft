-- acilis, harita, sistem
local function tap(x,y) return {"mouse_click",1,x,y}, {"mouse_up",1,x,y} end
SCRIPT = { {"tick",2}, {"dump","ana ekran"} }
local function add(...) for _,e in ipairs({...}) do SCRIPT[#SCRIPT+1]=e end end
add({"char","1"},{"tick"}) add({"dump","harita"})
add({"char","7"}) add({"dump","sistem? (harita ustunde 7 = ?)"})
