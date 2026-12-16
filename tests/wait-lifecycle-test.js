const fs=require('fs');const s=fs.readFileSync(process.env.HOME+'/workspace/projects/home-net/index.html','utf8');
const a=(x,m)=>{if(!x)throw new Error(m)};
a(s.includes('APP_VERSION="1.19.10"'),'version');
a(s.includes('deadlineAt:Date.now()+DISCOVER_TIMEOUT_MS'),'all commands deadline');
a(s.includes('فلم يُنفَّذ هذا الأمر على مودمك'),'explicit fail');
a(s.includes('fetchTimeout'),'speed timeout');
a(s.includes('لا بوابة متصلة ظاهرة للمتصفح الآن'),'compat result');
a(s.includes('انتهت مهلة رمز الربط'),'assistant expiry');
console.log('home wait lifecycle OK');
