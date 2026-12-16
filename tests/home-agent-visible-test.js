const fs=require('fs'),assert=require('assert');const s=fs.readFileSync(__dirname+'/../index.html','utf8');
assert(s.includes('var APP_VERSION="1.18.12"'));
assert(s.includes("main.parentNode.insertBefore(el,main)"));
assert(s.includes("panelEl.style.display=user()?'block':'none'"));
assert(s.includes('خطوة واحدة'));
assert(s.includes('▶️ تشغيل مساعد المنزل'));
console.log('home agent visible ok');
