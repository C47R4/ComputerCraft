// Tum .lua dosyalarinin sozdizimini denetler (luac yoksa). Kullanim: node cepos/test/syntax.js [dizin...]
// Gerekli: npm i luaparse
const luaparse=require('luaparse');const fs=require('fs'),path=require('path');
let bad=0;
function walk(d){for(const f of fs.readdirSync(d)){const p=path.join(d,f);
  if(f==='node_modules'||f.startsWith('.')) continue;
  if(fs.statSync(p).isDirectory()) walk(p); else if(p.endsWith('.lua')){
    try{luaparse.parse(fs.readFileSync(p,'utf8'),{luaVersion:'5.3'})}catch(e){bad++;console.log(p+': '+e.message)}}}}
for(const d of (process.argv.length>2?process.argv.slice(2):['.'])) walk(d);
console.log(bad?bad+' dosyada hata':'sozdizimi OK');process.exit(bad?1:0);
