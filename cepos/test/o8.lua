-- drone bulma, telemetri, elle eksenler, stream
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
add({"char","6"}, {"rednet_message",21,{t="here",name="Kartal"},"kargo_drone"}) add({"dump","drone bul"})
add(tap(3,4)) add({"rednet_message",21,{t="tel",armed=true,mode="travel",goal="call",pos={x=450,y=90,z=600},alt=90,msg="Yolda"},"kargo_drone"})
add({"dump","drone ana"})
add({"lua",function() SENT={} end}) add({"tick",2}) add({"lua",function() print("akis: tick sirasinda gonderilen", #SENT, SENT[1] and SENT[1][2].t) end})
add({"char","m"},{"key",keys.m}) add({"dump","diger"})
add({"key",keys.w}) add({"lua",function() local m=SENT[#SENT][2] print("W basili fwd=",m.fwd) end})
add({"key_up",keys.w}) add({"lua",function() local m=SENT[#SENT][2] print("W birakildi fwd=",m.fwd) end})
add({"key",keys.backspace},{"key",keys.backspace}) add({"lua",function() SENT={} end}) add({"tick",4})
add({"lua",function() print("drone kapandi, tick'te giden:", #SENT) end})
add({"char","1"}) add({"dump","haritada drone"})
