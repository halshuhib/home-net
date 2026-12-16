const fs=require('fs'),assert=require('assert');const s=fs.readFileSync(__dirname+'/../index.html','utf8');
assert(s.includes('var APP_VERSION="1.19.10"'));
assert(s.includes('اضغط الزر الأخضر أسفل'));
assert(s.includes('افتح الملف المنزّل بنقرتين على ويندوز متصل بشبكة البيت'));
assert(s.includes('أجهزتك تظهر هنا — اعتمد ما تعرفه'));
assert(s.includes('▶️ تشغيل مساعد المنزل'));
assert(!s.includes('⬇️ تثبيت مساعد المنزل المخفي'));
assert(!s.includes("confirmMsg('⚠️ تثبيت مساعد المنزل المخفي'"));
console.log('home agent simple ok');
