-- isinlanma: ana ekranda 8. uygulama, cihaz bulma, liste, gri yere de dokunulur (siraya girer),
-- sira gosterimi ve SIRAYI IPTAL ET
peripheral={getNames=function() return {"back"} end, getType=function() return "modem" end}
SENT={}
rednet={open=function() end, isOpen=function() return false end, send=function(id,m,p) SENT[#SENT+1]={id,m,p} end, broadcast=function(m,p) SENT[#SENT+1]={"*",m,p} end}
local function tap(x,y) return {"mouse_click",1,x,y}, {"mouse_up",1,x,y} end
local function sent() local t={} for _,s in ipairs(SENT) do if s[3]=="teleport" then t[#t+1]=tostring(s[1]).."<-"..tostring(s[2].t)..(s[2].key and (":"..s[2].key) or "") end end print("SENT: "..table.concat(t," ")) end
local ITEMS={{i=1,key="k1",name="Maden",ready=true},{i=2,key="k2",name="Asansor Kat 3",ready=false},
  {i=3,key="k3",name="Ev",ready=true},{i=4,key="k4",name="Kuzey Nether Kalesi Girisi",ready=true}}
local function list(busy,last,queued,waiting) local it={} for i,v in ipairs(ITEMS) do it[i]={i=v.i,key=v.key,name=v.name,here=v.ready,ready=v.ready} end
  if busy or waiting then for _,v in ipairs(it) do v.ready=false end end
  return {"rednet_message",42,{t="list",name="ISINLANMA",busy=busy,last=last,queued=queued,waiting=waiting,items=it},"teleport"} end
SCRIPT={ {"tick",2}, {"dump","ana ekran"} }
local function add(...) for _,e in ipairs({...}) do SCRIPT[#SCRIPT+1]=e end end
add({"char","8"}, {"tick",1}, {"dump","arama"})
add({"rednet_message",42,{t="here",name="ISINLANMA"},"teleport"}, {"tick",1})
add(list(nil,nil), {"tick",1}, {"dump","liste"})
add(tap(5,6), {"tick",0.5}, {"rednet_message",42,{t="go",ok=true,queued=true,name="Asansor Kat 3"},"teleport"},
  list(nil,nil,"Asansor Kat 3","Asansor Kat 3 donmedi"), {"tick",1}, {"dump","gri yer siraya girdi"})
add(tap(5,13), {"tick",0.5}, {"lua",sent}, {"rednet_message",42,{t="cancel",ok=true},"teleport"}, list(nil,nil), {"tick",1}, {"dump","sira iptal"})
add(tap(5,8), {"tick",0.5}, {"dump","Ev gonderiliyor"}, {"lua",sent})
add({"rednet_message",42,{t="go",ok=true,name="Ev"},"teleport"}, list("Ev","Ev"), {"tick",0.5}, {"dump","isinlaniyor"})
add(list(nil,"Ev"), {"tick",1}, {"dump","son yer"})
add({"key",keys.backspace}, {"tick",1}, {"dump","ana ekran ozet"})
