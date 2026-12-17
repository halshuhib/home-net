// 1.19.21 / home-agent-11: تعمل الآن / ساكنة صفوفاً قابلة للتوسيع.
// Fixture يعيد سيناريو حسين: لقطة 2026-12-16 قبل إعادة الضبط
// (آيفون 192.168.1.73، جهاز آخر 192.168.1.120)، ثم مسح جديد بعد
// home-agent-11 يغيّر IP الآيفون بنفس MAC، يختفي الآخر، ويظهر المودم.
const fs=require('fs'),assert=require('assert');
const root=__dirname+'/..';
const html=fs.readFileSync(root+'/index.html','utf8');
const bat=fs.readFileSync(root+'/assistant/home-agent.bat','utf8');
const sw=fs.readFileSync(root+'/sw.js','utf8');
let n=0;const ok=(c,m)=>{assert(c,m);n++;};

// إصدارات وحد قبول
ok(html.includes('APP_VERSION="1.19.21"'),'portal 1.19.21');
ok(html.includes('assistant/home-agent.bat?v=1.19.21'),'fresh bat url');
ok(html.includes('BLOCK_AGENT_MIN_VERSION=14'),'min agent 14 unified scope proof');
ok(html.includes('أقدم من home-agent-14'),'old agent message');
ok(html.includes('SCAN_FRESH_MS=10*60*1000'),'freshness threshold 10 minutes unified');
ok(bat.includes("agentVersion=(FsStr 'home-agent-14')"),'agent 10 heartbeat');
ok(sw.includes('home-net-v1.19.21'),'sw cache bumped');

// المساعد: مسح فوري أول تشغيل + دوري + بعد الحظر + ping للمودم
ok(bat.includes('$lastScanAt=$null; $scanIntervalSec=180'),'first run scan immediate, 180s interval');
ok(bat.includes("id='periodic-scan'"),'periodic scan fixed id (no new Firestore field)');
ok(bat.includes('$forceScan=$true'),'scan after block/unblock');
ok(bat.includes('$targets[[string]$net.gateway]=$true'),'gateway in ping targets so modem appears');
ok(bat.includes('Start-Sleep -Seconds 20'),'heartbeat loop unchanged');

// دوال نقية من الصفحة نفسها
const m=html.match(/\/\*DEVICE_PRESENCE_START[\s\S]*?\/\*DEVICE_PRESENCE_END\*\//);
ok(m,'presence block extractable');
eval(m[0]);
const idm=html.match(/\/\*DEVICE_IDENTITY_START\*\/([\s\S]*?)\/\*DEVICE_IDENTITY_END\*\//);
eval(idm[1]);

// لقطة ما قبل إعادة الضبط (كما في لقطة حسين)
const oldScanAt='2026-12-16T16:01:56.000Z'; // 7:01:56م الرياض
let devices=[
 {id:'dev-iphone',name:'آيفون حسين',mac:'CE:1A:88:D6:B3:52',ip:'192.168.1.73',
  source:'assistant',seenAt:oldScanAt,lastSeenAt:oldScanAt,approvalStatus:'approved',blocked:false,archived:false,memberId:''},
 {id:'dev-other',name:'جهاز آخر',mac:'DE:70:4E:21:81:33',ip:'192.168.1.120',
  source:'assistant',seenAt:oldScanAt,lastSeenAt:oldScanAt,approvalStatus:'approved',blocked:false,archived:false,memberId:''},
];
let home={gatewayIp:'192.168.1.1',gatewayMac:'',ssid:'Zain-5G',routerModel:'Huawei LG8245X6-10',lastScanAt:oldScanAt};
// قبل أي مسح جديد: البيانات قديمة، لا أحد «يعمل الآن»، الكل ساكن
let cls=classifyDevices(devices,home,Date.parse('2026-12-17T17:25:00.000Z'));
ok(cls.stale===true&&cls.counts.online===0&&cls.counts.idle===2,'stale snapshot: nobody online, 2 idle');
ok(canBlockDevice(devices[0],home,Date.parse('2026-12-17T17:25:00.000Z')).ok===false,'idle block disabled with reason');

// مسح home-agent-11 الجديد: IP الآيفون تغيّر، الآخر اختفى، المودم ظهر
const newScanAt='2026-12-17T17:26:00.000Z';
const scan={ssid:'Zain-5G',gatewayIp:'192.168.1.1',gatewayMac:'AA:BB:CC:DD:EE:01',
  modemBrand:'Huawei',modemModel:'LG8245X6-10',scannedAt:newScanAt,devices:[
  {ip:'192.168.1.1',mac:'AA:BB:CC:DD:EE:01',name:'',role:'gateway'},
  {ip:'192.168.1.45',mac:'CE:1A:88:D6:B3:52',name:'iPhone',role:'',sources:['arp','neighbor'],score:100,replied:true},
  {ip:'192.168.1.60',mac:'11:22:33:44:55:66',name:'Galaxy-S24',role:'',sources:['modem'],score:80,modemListed:true},
]};
let res=applyScanToDevices(devices,scan,{identity:deviceIdentity,
  approvalFor:()=>'pending',newId:()=>'dev-new'});
ok(res.emptyScan===false&&res.online===2,'scan applied: 2 clients online (modem excluded)');
devices=res.devices;home={...home,gatewayMac:res.gatewayMac,lastScanAt:newScanAt};
const iphone=devices.find(d=>d.mac==='CE:1A:88:D6:B3:52');
ok(iphone.ip==='192.168.1.45'&&iphone.prevIp==='192.168.1.73','IP updated by MAC, prev kept');
ok(iphone.lastSeenAt===newScanAt&&iphone.presence==='online'&&iphone.seenCount===1,'last seen + count updated');
const other=devices.find(d=>d.mac==='DE:70:4E:21:81:33');
ok(other.presence==='idle'&&other.ip==='192.168.1.120'&&other.lastSeenAt===oldScanAt&&!other.archived,
  'absent device idle, old IP kept as last, not deleted/archived');
const modem=devices.find(d=>d.isGateway);
ok(modem&&modem.role==='gateway'&&modem.approvalStatus==='approved'&&modem.blocked===false,'modem row identified');
cls=classifyDevices(devices,home,Date.parse(newScanAt)+60000);
ok(cls.counts.online===2&&cls.counts.idle===1&&cls.counts.clients===3&&cls.counts.gateway===1,
  'counts: online 2, idle 1, modem outside client count');
ok(cls.counts.pending===1,'new device pending inside sections');
ok(canBlockDevice(modem,home,Date.parse(newScanAt)).ok===false,'modem has no block');
ok(canBlockDevice(iphone,home,Date.parse(newScanAt)).ok===true,'online device blockable by MAC');
ok(canBlockDevice(other,home,Date.parse(newScanAt)).code==='idle','idle block disabled honestly');

// انتقال ساكن ← تعمل عند عودته بIP جديد؛ والآيفون يصير ساكناً بعد
// انتهاء نافذة دليله (10 دقائق) لا بمجرد غياب مسح واحد (1.19.21)
const scan2={...scan,scannedAt:'2026-12-17T17:37:00.000Z',devices:[
  {ip:'192.168.1.1',mac:'AA:BB:CC:DD:EE:01',role:'gateway'},
  {ip:'192.168.1.99',mac:'DE:70:4E:21:81:33',name:'DESKTOP-ABC',role:'',sources:['arp','neighbor'],score:100,replied:true}]};
res=applyScanToDevices(devices,scan2,{identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'x'});
devices=res.devices;home={...home,lastScanAt:scan2.scannedAt};
cls=classifyDevices(devices,home,Date.parse(scan2.scannedAt)+30000);
ok(cls.online.some(d=>d.mac==='DE:70:4E:21:81:33'&&d.ip==='192.168.1.99'),'idle->online with new IP');
ok(cls.idle.some(d=>d.mac==='CE:1A:88:D6:B3:52'),'online->idle after evidence window expires');
ok(devices.find(d=>d.mac==='DE:70:4E:21:81:33').seenCount===1,'seen count increments on return');

// مسح فارغ (فحص دعم) لا يوسم أحداً ساكناً
res=applyScanToDevices(devices,{scannedAt:'2026-12-17T17:38:00.000Z',devices:[]},{});
ok(res.emptyScan===true&&res.devices.find(d=>d.mac==='DE:70:4E:21:81:33').presence==='online',
  'empty/support scan marks nobody idle');

// مساعد مطفأ: زر التحديث فشل صريح، ومتصل: ينجح الطلب
let pf=refreshPreflight(null,Date.now());
ok(pf.ok===false&&pf.code==='agent_offline'&&/لم ننشئ طلباً معلقاً/.test(pf.reason),'refresh offline explicit failure');
pf=refreshPreflight({agentStatus:'running',desiredState:'running',agentVersion:'home-agent-14',
  lastSeenAt:new Date().toISOString()},Date.now());
ok(pf.ok===true&&pf.note==='', 'refresh online ok');
pf=refreshPreflight({agentStatus:'running',desiredState:'running',agentVersion:'home-agent-9',
  lastSeenAt:new Date().toISOString()},Date.now());
ok(pf.ok===true&&/home-agent-14/.test(pf.note),'old agent manual refresh + update note');
// بيانات قديمة بعد توقف المساعد: الكل ساكن/غير مؤكد
cls=classifyDevices(devices,home,Date.parse(scan2.scannedAt)+11*60000);
ok(cls.stale===true&&cls.counts.online===0,'agent off >10min: stale, nobody shown connected');

// عرض الصفوف القابلة للتوسيع (لا بطاقات عريضة) + بحث + أرشفة لا حذف
for(const k of ['<details class="dev-row"','▾ توسيع','تعمل الآن (','ساكنة (',
  '📡 المودم / بوابة الشبكة','لا زر حظر له','🔄 تحديث الأجهزة الآن',
  'filterDeviceRows','IP الأخير — قديم','مرات الظهور في المسوح',
  'السرعة الآن: --','أرشفة','الاستعادة من «الأجهزة المؤرشفة»',
  'بيانات قديمة منذ','آخر مسح أجهزة'])
  ok(html.includes(k),'rows UI: '+k);
ok(!/>حذف الجهاز</.test(html)&&!/deleteDevice/.test(html),'no device delete button/function');
ok(html.includes("archiveItem('devices'"),'archive with confirm path kept');
ok(html.includes('archivedHtml("devices","الأجهزة المؤرشفة")'),'archived restore section kept');
// توسيع/طي: details/summary أصلية قابلة للطي دون JS
ok((html.match(/<details class="dev-row/g)||[]).length>=3,'expandable rows present (modem/device/pending)');

console.log('1.19.21 device presence rows OK ('+n+' checks)');
