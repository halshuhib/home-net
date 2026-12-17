// 1.18.7 مساعد ويندوز عربي مبسط: خطوات مرقمة 1-4، نتيجة عربية، نافذة تبقى مفتوحة، CRLF
const fs=require('fs');
const idx=fs.readFileSync(process.env.HOME+'/workspace/projects/home-net/index.html','utf8');
const batBuf=fs.readFileSync(process.env.HOME+'/workspace/projects/home-net/assistant/home-net-assistant.bat');
const bat=batBuf.toString('utf8');
const a=(x,m)=>{if(!x)throw new Error(m)};
a(idx.includes('APP_VERSION="1.19.11"'),'version');
// مصدر واحد للمساعد: القالب المستقل يُجلب ويُهيأ، لا مولّد مضمّن ميت
a(!idx.includes('assistantBatText'),'dead embedded generator removed');
a(idx.includes('assistant/home-net-assistant.bat?v=1187'),'fetch template v1187');
a(idx.includes('split("__HN_LINK_CODE__")')&&idx.includes('split("__HN_API_KEY__")'),'both placeholders substituted');
// خطوات مرقمة بالعربية وبترتيبها
const steps=['[1/4] التأكد أن الكمبيوتر متصل بشبكة البيت','[2/4] البحث عن الأجهزة المتصلة','[3/4] التعرف على المودم','[4/4] إرسال النتيجة إلى حسابك'];
let pos=-1; for(const s of steps){const i=bat.indexOf(s);a(i>pos,'step order: '+s);pos=i;}
// نتيجة عربية نجاح/لم يكتمل مع سبب وخطوة تالية، في الغلاف وفي PowerShell
for(const s of ['النتيجة: نجاح','النتيجة: لم يكتمل','السبب:','الخطوة التالية:','اضغط Enter للإغلاق'])a(bat.includes(s),'arabic result: '+s);
a(!bat.includes('RESULT:'),'no english result banner');
a(bat.includes('trap {'),'trap failure banner');
// سؤال واحد فقط عند الحاجة: pause أخير، لا Read-Host ولا بيانات دخول مودم
a((bat.match(/pause >nul/g)||[]).length===1,'single pause');
a(!bat.includes('Read-Host')&&!bat.includes('Get-Credential'),'no credential prompt');
a(bat.includes('بلا كلمة مرور للمودم'),'no modem password in main path');
a(idx.includes('لا حاجة لكلمة مرور مودمك'),'platform says no modem password');
// OptiXstar صراحة دعم جزئي قراءة وربط دون وعد تحكم + تعرف محسّن
for(const s of ['LG8245X6-10','OptiXstar','دعمه جزئي: قراءة وربط','دون وعد بالتحكم بالمودم','UpnpByIp','WWW-Authenticate'])a(bat.includes(s),'optixstar detect: '+s);
a(idx.includes('model:"LG8245X6-10"')&&idx.includes('فحص دخول فعلي بحساب user')&&idx.includes('لا يُعلن إلا بعد إعادة قراءة'),'optixstar in supported list');
// CRLF في كل سطر وينتهي به
a(batBuf.includes(Buffer.from('\r\n')),'has CRLF');
a(!/(?<!\r)\n/.test(bat),'no bare LF');
a(bat.endsWith('\r\n'),'ends CRLF');
a(idx.includes('ستبقى نافذته مفتوحة'),'platform tells user window stays open');
console.log('home-net assistant arabic window OK');
