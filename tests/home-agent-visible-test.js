const fs=require('fs'),assert=require('assert');const s=fs.readFileSync(__dirname+'/../index.html','utf8');
assert(s.includes('var APP_VERSION="1.19.10"'));
assert(s.includes("homeAgentSlot"));assert(s.includes("slot.appendChild(el)"));
assert(s.includes("document.getElementById('homeAgentSlot'))?'block':'none'"));
assert(s.includes('🏠 شبكتي وأجهزتي'));assert(s.includes('إيقاف المساعد'));
assert(s.includes('▶️ تشغيل مساعد المنزل'));
console.log('home agent visible ok');
