const fs=require('fs');const s=fs.readFileSync(process.env.HOME+'/workspace/projects/home-net/index.html','utf8');
const a=(x,m)=>{if(!x)throw new Error(m)};
a(s.includes('APP_VERSION="1.19.10"'),'version');
a(s.includes('سُجل طلب الاكتشاف فقط، ولم يبدأ الفحص بعد'),'waiting msg');
a(s.includes('DISCOVER_TIMEOUT_MS=90000')&&s.includes('deadlineAt'),'deadline');
a(s.includes('انتهت مهلة 90 ثانية دون أي دليل تنفيذ'),'timeout failure');
a(s.includes('h.discoveryStatus="failed"'),'home failed');
a(s.includes('c.status="done"')&&s.includes('وصل فحص فعلي'),'evidence success');
console.log('home discover lifecycle OK');
