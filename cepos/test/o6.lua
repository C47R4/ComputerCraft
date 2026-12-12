-- konum olusturma, ayrinti, pusula, hedef sayfasindan yeni konum (Enter)
peripheral={getNames=function() return {"back"} end, getType=function() return "modem" end}
SENT={}
rednet={open=function() end, isOpen=function() return false end, send=function(id,m,p) SENT[#SENT+1]={id,m,p} end, broadcast=function(m,p) SENT[#SENT+1]={"*",m,p} end}
local ST={t="v_status",
  teams={{name="Alfa",kind="group",state="mining",msg="Kaziyor",prog=0.4,on=2,tot=3,minFuel=420,auto=true,autoY=12,members={{id=11,slot="leader"},{id=12},{id=13}}}},
  turtles={{id=11,char="A",online=true,busy=true,state="vein",pos={x=440,y=73,z=640},unit="Alfa",top="Alfa",slot="leader",fuel=4000,fuelCap=5000},
           {id=12,char="B",online=true,state="follow",pos={x=441,y=73,z=641},unit="Alfa",top="Alfa",fuel=420,fuelCap=5000},
           {id=13,char="C",online=false,seenAgo=300,pos={x=420,y=40,z=600},unit="Alfa",top="Alfa",fuel=0}},
  alerts={}, outposts={{name="Ana",pos={x=430,y=73,z=620},points={}}}}
local ST2={}
for k,v in pairs(ST) do ST2[k]=v end
ST2.alerts={{key="a1",sev="crit",text="#13 kayip (5 dk)",mid=13,age=10}}
local function tap(x,y) return {"mouse_click",1,x,y}, {"mouse_up",1,x,y} end
SCRIPT = { {"tick",2} }
local function add(...) for _,e in ipairs({...}) do SCRIPT[#SCRIPT+1]=e end end
local function typ(s) for c in s:gmatch(".") do add({"char",c}) end end
add({"char","3"}) add({"dump","konumlar bos"})
add(tap(3,2)) typ("Maden girisi") add(tap(3,15), tap(22,12), tap(22,12)) add({"dump","form dolu"})
add(tap(2,20)) add({"dump","kaydedildi -> ayrinti"})
add(tap(3,6)) add({"dump","YOL TARIFI -> pusula"})
add({"key",keys.backspace}) add({"dump","geri -> konum ayrinti"})
add({"key",keys.backspace}) add({"dump","geri -> liste"})
add({"key",keys.backspace},{"char","1"}) add(tap(15,20)) add({"dump","harita > HEDEF"})
add(tap(3,4)) add({"key",keys.enter}) add({"dump","hedef: + yeni konum (form)"})
typ("Ev") add({"key",keys.enter}) typ("100") add({"key",keys.enter}) typ("64") add({"key",keys.enter}) typ("-200") add({"key",keys.enter})
add({"dump","Enter ile kaydet -> haritaya hedef olarak"})
add({"lua",function() print(FILES["waypoints.db"]) print("hedef.db", FILES["cepos/hedef.db"]) end})
