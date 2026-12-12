colors = {}
local cn = {"white","orange","magenta","lightBlue","yellow","lime","pink","gray","lightGray","cyan","purple","blue","brown","green","red","black"}
for i,n in ipairs(cn) do colors[n] = 2^(i-1) end
keys = { space=57, leftShift=42, rightShift=54, backspace=14, enter=28, numPadEnter=156, tab=15, up=200, down=208, left=203, right=205, pageUp=201, pageDown=209 }
do local codes={q=16,w=17,e=18,r=19,t=20,y=21,u=22,i=23,o=24,p=25,a=30,s=31,d=32,f=33,g=34,h=35,j=36,k=37,l=38,z=44,x=45,c=46,v=47,b=48,n=49,m=50} for k,v in pairs(codes) do keys[k]=v end end
local W,H = 26,20
local grid, cx, cy, fg, bg = {}, 1, 1, "0", "f"
local function hexc(c) return string.format("%x", math.floor(math.log(c,2)+0.5)) end
local function clear() for y=1,H do grid[y]={} for x=1,W do grid[y][x]={" ","0",bg} end end end
term = {
  getSize=function() return W,H end,
  setCursorPos=function(x,y) cx,cy=x,y end, getCursorPos=function() return cx,cy end,
  setTextColor=function(c) fg=hexc(c) end, setBackgroundColor=function(c) bg=hexc(c) end,
  setCursorBlink=function(b) BLINK=b end, clear=function() clear() end,
  write=function(s) s=tostring(s) for i=1,#s do local x=cx+i-1 if grid[cy] and x>=1 and x<=W then grid[cy][x]={s:sub(i,i),fg,bg} end end cx=cx+#s end,
  blit=function(t,f,b) for i=1,#t do local x=cx+i-1 if grid[cy] and x>=1 and x<=W then grid[cy][x]={t:sub(i,i),f:sub(i,i),b:sub(i,i)} end end cx=cx+#t end,
}
clear()
function DUMP(label, showbg)
  print("=== "..label.." ===")
  for y=1,H do local l={} local b={} for x=1,W do local c=grid[y][x][1]; local code=c:byte(); if code<32 or code>126 then c="*" end l[#l+1]=c; b[#b+1]=grid[y][x][3] end
    print(string.format("%2d|%s|%s", y, table.concat(l), showbg and table.concat(b) or "")) end
  print("cursor", cx, cy, BLINK)
end
FILES = {}
local function norm(p) p = tostring(p):gsub("^/+",""):gsub("/+$",""); return p end
DIRS = { [""] = true }
fs = {
  exists=function(p) p=norm(p) return FILES[p]~=nil or DIRS[p]~=nil end,
  open=function(p,m)
    p=norm(p)
    if m=="r" then if not FILES[p] then return nil end local d=FILES[p] local pos=1
      return {readAll=function() local r=d:sub(pos) pos=#d+1 return r end,
        readLine=function() if pos>#d then return nil end local e=d:find("\n",pos,true) local l if e then l=d:sub(pos,e-1) pos=e+1 else l=d:sub(pos) pos=#d+1 end return l end,
        close=function() end} end
    local buf={} if m=="a" and FILES[p] then buf[1]=FILES[p] end
    return {write=function(s) buf[#buf+1]=s end, writeLine=function(s) buf[#buf+1]=s.."\n" end, close=function() FILES[p]=table.concat(buf) end}
  end,
  combine=function(a,b) local r = norm(a) if r~="" then r=r.."/" end return r..norm(b) end,
  getDir=function(p) p=norm(p) return p:match("^(.*)/[^/]*$") or "" end,
  list=function(p) p=norm(p) local out={} for k in pairs(FILES) do local d,n=k:match("^(.*)/([^/]*)$") if (d or "")==p then out[#out+1]=n or k end end return out end,
  makeDir=function(p) DIRS[norm(p)]=true end,
  isDir=function(p) return DIRS[norm(p)]~=nil end, delete=function(p) FILES[norm(p)]=nil end, getFreeSpace=function() return 1e6 end,
  getSize=function(p) return #(FILES[norm(p)] or "") end,
}
local function ser(v, ind)
  ind = ind or ""
  if type(v)=="table" then local o={"{"} for k,x in pairs(v) do local ks = type(k)=="number" and ("["..k.."]") or ("[\""..k.."\"]") o[#o+1]=ind.."  "..ks.."="..ser(x,ind.."  ").."," end o[#o+1]=ind.."}" return table.concat(o,"\n") end
  if type(v)=="string" then return string.format("%q", v) end
  return tostring(v)
end
textutils = { serialize=function(v) return ser(v) end,
  unserialize=function(s) local f=load("return "..s) if not f then return nil end local ok,r=pcall(f) return ok and r or nil end,
  formatTime=function(t,h24) return string.format("%d:%02d", math.floor(t), math.floor((t%1)*60)) end }
local EPOCH = 1000000
os.epoch=function() return EPOCH end
os.time=function() return 14.5 end
os.day=function() return 12 end
local tid=0
PENDING={}
os.startTimer=function() tid=tid+1 PENDING[#PENDING+1]=tid return tid end
os.cancelTimer=function(id) for i,v in ipairs(PENDING) do if v==id then table.remove(PENDING,i) break end end end
os.getComputerLabel=function() return nil end
os.reboot=function() print("[REBOOT]") end
shell={getRunningProgram=function() return "cepos/boot.lua" end}
os.getComputerID=function() return 7 end
QUEUE = {}
os.queueEvent=function(...) QUEUE[#QUEUE+1]=table.pack(...) end
os.pullEvent=function(f) return coroutine.yield(f) end
os.pullEventRaw=os.pullEvent
os.sleep=function(t) local id=os.startTimer(t) repeat local e,i=os.pullEvent("timer") until i==id end
sleep=os.sleep
peripheral={getNames=function() return {} end, getType=function() end, find=function() end}
rednet={open=function() end, isOpen=function() return false end, send=function() end, broadcast=function() end}
gps={locate=function() return 433.3,73.0,627.8 end}
pocket = {}
function RUNMAIN(main)
  local co=coroutine.create(main)
  local function res(...) local ok,err=coroutine.resume(co,...) if not ok then print("ERROR",err) os.exit(1) end end
  res()
  for _,e in ipairs(SCRIPT) do
    if coroutine.status(co)=="dead" then print("[OS bitti]") return end
    if e[1]=="dump" then DUMP(e[2], e[3])
    elseif e[1]=="lua" then e[2]()
    elseif e[1]=="tick" then
      for n=1,(e[2] or 1) do EPOCH=EPOCH+500 local ps=PENDING PENDING={} for _,id in ipairs(ps) do QUEUE[#QUEUE+1]=table.pack("timer",id) end
        while #QUEUE>0 do res(table.unpack(table.remove(QUEUE,1))) end end
    else
      QUEUE[#QUEUE+1]=table.pack(table.unpack(e))
      while #QUEUE>0 do local ev=table.remove(QUEUE,1) res(table.unpack(ev,1,ev.n)) end
    end
  end
end
