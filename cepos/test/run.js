// CepOS'u node icinde (fengari, Lua 5.3) sahte CC API'leriyle calistirir.
// Kullanim (repo kokunden): node cepos/test/run.js cepos/test/o2.lua
// Gerekli: npm i fengari   (NODE_PATH ile ya da repo kokunde node_modules)
const {lua,lauxlib,lualib,to_luastring}=require('fengari');
const fs=require('fs'),path=require('path');
const L=lauxlib.luaL_newstate(); lualib.luaL_openlibs(L);
const root=path.resolve(__dirname,'..');
function luaStr(s){let eq='=';while(s.includes(']'+eq+']'))eq+='=';return '['+eq+'[\n'+s+']'+eq+']'}
let files='';
(function walk(d){for(const f of fs.readdirSync(d)){const p=path.join(d,f);
  if(p===__dirname) continue;
  if(fs.statSync(p).isDirectory()){walk(p)}else if(p.endsWith('.lua')){const rel='cepos/'+path.relative(root,p);
  files+=`FILES[${JSON.stringify(rel)}]=${luaStr(fs.readFileSync(p,'utf8'))}\nDIRS[${JSON.stringify(path.dirname(rel))}]=true\n`}}})(root);
const src=fs.readFileSync(path.join(__dirname,'prelude.lua'),'utf8')+"\n"+files+"\nDIRS['cepos']=true\n"+fs.readFileSync(process.argv[2],'utf8')+
 "\nRUNMAIN(function() local f=fs.open('cepos/boot.lua','r') local src=f.readAll() f.close() local fn=assert(load(src,'@boot.lua','t',_ENV)) fn() end)";
if(lauxlib.luaL_loadbuffer(L,to_luastring(src),null,to_luastring("t"))!==0){console.log(lua.lua_tojsstring(L,-1));process.exit(1)}
if(lua.lua_pcall(L,0,0,0)!==0){console.log("ERR",lua.lua_tojsstring(L,-1));process.exit(1)}
