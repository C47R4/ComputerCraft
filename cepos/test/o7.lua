-- hedef kaldirma, depo cokme yalitimi, sistem, kayit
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
FILES["waypoints.db"]='{ {id=1,name="Maden girisi",color=16384,x=433,y=75,z=627} }'
local function tap(x,y) return {"mouse_click",1,x,y}, {"mouse_up",1,x,y} end
SCRIPT = { {"tick",2} }
local function add(...) for _,e in ipairs({...}) do SCRIPT[#SCRIPT+1]=e end end
local function typ(s) for c in s:gmatch(".") do add({"char",c}) end end
add({"char","1"}) add(tap(15,20)) add(tap(3,2))
add({"dump","hedef kaldirildi -> harita"})
add(tap(15,20)) add(tap(3,3)) 
typ("Ev") add({"key",keys.enter}) typ("100") add({"key",keys.enter}) typ("64") add({"key",keys.enter}) typ("-200") add({"key",keys.enter})
add({"dump","Enter ile kaydet -> harita, hedef Ev"})
add({"lua",function() print("--- crash testi: depo'ya bozuk veri") end})
add({"key",keys.backspace}, {"char","5"}, {"rednet_message",9,{1},"storage_data_ping"})
add({"dump","depo coktu -> bildirim, ana ekran"})
add({"char","7"}) add({"dump","sistem"})
add(tap(3,19)) add({"dump","kayit"})
