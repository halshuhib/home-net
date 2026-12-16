const fs=require('fs');const s=fs.readFileSync(process.env.HOME+'/workspace/projects/home-net/index.html','utf8');
const a=(x,m)=>{if(!x)throw new Error(m)};
a(s.includes('APP_VERSION="1.19.10"'),'version');
a(s.includes('verificationStatus:sourceType==="phone_hotspot"?"not_applicable":"pending"'),'pending');
a(s.includes('لم نتحقق بعد أنه متصل أو صحيح'),'honest msg');
a(s.includes('بانتظار تحقق المساعد وبصمة MAC'),'badge');
a(s.includes('home.verificationStatus="verified"'),'assistant verifies');
console.log('home modem verification OK');
