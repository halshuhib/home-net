const fs=require('fs'),assert=require('assert');
const html=fs.readFileSync(__dirname+'/../index.html','utf8');
assert(html.includes('APP_VERSION="1.19.10"'));
for(const k of ['deviceEventsHtml','سجل الأحداث — ماذا يجري الآن؟','🚫 حظر الجهاز','طلب الحظر مسجل — لم يُحظر بعد','⏳ بانتظار التنفيذ','✅ تم التنفيذ','❌ لم يُنفَّذ'])assert(html.includes(k),k);
console.log('home-net block/events clarity OK');
