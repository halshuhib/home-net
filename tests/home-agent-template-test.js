const fs=require('fs'),assert=require('assert');
const bat=fs.readFileSync(__dirname+'/../assistant/home-agent.bat','utf8');
const idx=fs.readFileSync(__dirname+'/../index.html','utf8');
const sw=fs.readFileSync(__dirname+'/../sw.js','utf8');
assert(idx.includes('APP_VERSION="1.19.16"'));
assert(idx.includes('assistant/home-agent.bat?v=1.19.16'));
assert(sw.includes('home-net-v1.19.16'));
assert(idx.includes(".split('__PROJECT__').join(PROJECT)"));
assert(idx.includes(".split('__PORTAL__').join(PORTAL)"));
assert(idx.includes(".split('__FORMAT__').join(FORMAT)"));
assert(idx.includes('template-placeholder:'),'leftover placeholder guard');
let tpl=bat.split('__AGENT_ID__').join('test-agent-id').split('__PROJECT__').join('home-net-a9797')
  .split('__API_KEY__').join('test-key').split('__PORTAL__').join('https://halshuhib.github.io/home-net/')
  .split('__APP_NAME__').join('شبكتي المنزلية').split('__INSTALL_NAME__').join('ShabakatiHome')
  .split('__FORMAT__').join('home-net-assistant');
assert(!/__[A-Z_]+__/.test(tpl),'no placeholder remains');
assert(tpl.includes('home-net-a9797'));
assert(tpl.includes('https://halshuhib.github.io/home-net/'));
console.log('home agent template OK');
