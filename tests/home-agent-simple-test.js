const fs=require('fs'),assert=require('assert');const s=fs.readFileSync(__dirname+'/../index.html','utf8');
assert(s.includes('var APP_VERSION="1.18.12"'));
assert(s.includes('خطوة واحدة: اضغط الزر، ثم افتح الملف الذي ينزّل'));
assert(s.includes('▶️ تشغيل مساعد المنزل'));
assert(!s.includes('⬇️ تثبيت مساعد المنزل المخفي'));
assert(!s.includes("confirmMsg('⚠️ تثبيت مساعد المنزل المخفي'"));
console.log('home agent simple ok');
