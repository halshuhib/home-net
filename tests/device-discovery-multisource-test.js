// 1.19.24 / home-agent-12: كشف متعدد المصادر بعد بلاغ حسين الحي
// 2026-12-17 21:06-21:11 (v2.1.40/1.19.16): آيفونه على الشبكة الثانية
// IP .19 لم يجده النظام، تعمل الآن 6 + المودم، ساكنة 3 وآيفونه آخر
// ظهور قبل دقيقتين ساكن، الشبكة الثانية والموسعات غير مقروءة،
// panel networks read ssids=0 كل ~28 ثانية، autoscan devices=8،
// والطراز LG8245X6 بلا -10. أسماء الشبكات فيكستشر فقط، لا بذرة إنتاج.
const fs=require('fs'),assert=require('assert');
const root=__dirname+'/..';
const html=fs.readFileSync(root+'/index.html','utf8');
const bat=fs.readFileSync(root+'/assistant/home-agent.bat','utf8');
const sw=fs.readFileSync(root+'/sw.js','utf8');
let n=0;const ok=(c,m)=>{assert(c,m);n++;};

// إصدارات وسياسات موحدة
ok(html.includes('APP_VERSION="1.19.25"'),'portal 1.19.24');
ok(html.includes('assistant/home-agent.bat?v=1.19.25'),'fresh bat url');
ok(bat.includes("agentVersion=(FsStr 'home-agent-17')"),'agent 12 heartbeat');
ok(sw.includes('home-net-v1.19.25'),'sw cache bumped');
ok(html.includes('BLOCK_AGENT_MIN_VERSION=17'),'block min agent 14 scope proof');
ok(bat.includes('$scanIntervalSec=180'),'scan every 3 minutes kept');
ok(html.includes('SCAN_FRESH_MS=10*60*1000'),'freshness 10 minutes kept');
ok(!/Zain-[45]G/.test(html)&&!/Zain-[45]G/.test(bat),'no seeded network names in production');

// المساعد: مصادر متعددة، قائمة مودم تُضيف لا تُغني فقط، تهدئة لوحة
for(const k of ['Get-NetNeighbor','GetLanUserDevInfo.asp','getuserdevinfo.asp',
  'USERDeviceNew','stUserDevInfoPTVDF','Invoke-PingRound','Add-ScanDevice',
  'PanelNextTryAt','panel-backoff','modem panel page','scan diag',
  'login-page-session-or-permission','no-device-records-in-page',
  'Get-OptiXstarModel','scanDiagnostic','Get-ScanEvidence','prefixLength'])
  ok(bat.includes(k),'agent: '+k);
// قراءة اللوحة داخل المسح فقط مع backoff متدرج، لا مع كل نبضة
ok(bat.includes('$delays=@(180,360,720,1800)'),'panel backoff 3/6/12/30 min');
ok(!/panel networks read/.test(bat),'no per-heartbeat panel read log path');
// سجل آمن: لا كلمة مرور ولا محتوى صفحة في سطر التشخيص
const diagLine=bat.split('\n').find(l=>l.includes("Log ('scan diag"));
ok(diagLine&&!/pass|cred|body/i.test(diagLine),'scan diag log has no secret/content');
ok(diagLine.includes('found=['),'scan diag logs found ip/mac pairs');
// الطراز: الأطول أولاً عبر الجسم كله
ok(bat.indexOf("'LG8245X6-10','HG8245X6-10'")<bat.indexOf("'LG8245X6','HG8245X6'"),
  'model longest variant checked first');

// دوال نقية من الصفحة
const m=html.match(/\/\*DEVICE_PRESENCE_START[\s\S]*?\/\*DEVICE_PRESENCE_END\*\//);
ok(m,'presence block');eval(m[0]);
const idm=html.match(/\/\*DEVICE_IDENTITY_START\*\/([\s\S]*?)\/\*DEVICE_IDENTITY_END\*\//);
eval(idm[1]);

const GW='AA:BB:CC:DD:EE:01',EXT='AA:BB:CC:DD:EE:02',
  IPHONE='CE:1A:88:D6:B3:52',PC='11:22:33:44:55:66',TV='22:33:44:55:66:77';
const t0='2026-12-17T18:00:00.000Z'; // 21:00 الرياض
let devices=[
 {id:'dev-iphone',name:'آيفون حسين',mac:IPHONE,ip:'192.168.1.73',source:'assistant',
  seenAt:t0,lastSeenAt:t0,approvalStatus:'approved',blocked:false,archived:false,memberId:''}];
let home={gatewayIp:'192.168.1.1',gatewayMac:GW,ssid:'Net-A',routerModel:'Huawei LG8245X6',lastScanAt:t0};

// 1) ARP يفوّت الآيفون (نوم/عزل بين الشبكتين) وقائمة المودم تجده على
//    الشبكة الثانية .19؛ الكمبيوتر على الأولى؛ موسع وجهاز خلفه.
//    ARP عنده صف قديم .73 لنفس MAC يجب ألا يفوز على .19.
const t1='2026-12-17T18:07:08.000Z';
const scan1={ssid:'Net-A',ssids:['Net-A','Net-B'],secondSsidUnknown:false,
  gatewayIp:'192.168.1.1',gatewayMac:GW,modemBrand:'Huawei',modemModel:'LG8245X6-10',
  scannedAt:t1,
  scanDiagnostic:{scannedAt:t1,pcSsid:'Net-A',pcIp:'192.168.1.10',gatewayIp:'192.168.1.1',
    prefixLength:24,subnet:'192.168.1.0/24',mergedCount:5,
    sources:{modem:{count:3,ok:true,note:'both-ssids-read-from-modem',pages:[
      {path:'/html/bbsp/common/GetLanUserDevInfo.asp',status:200,length:900,count:3,reason:''}]},
      neighbor:{count:2},arp:{count:3},ping:{count:2}}},
  devices:[
  {ip:'192.168.1.1',mac:GW,role:'gateway',sources:['arp','neighbor'],score:100},
  {ip:'192.168.1.10',mac:PC,name:'PC',role:'this-pc',ssid:'Net-A',sources:['this-pc'],score:100},
  {ip:'192.168.1.2',mac:EXT,name:'LivingRoom-Extender',role:'extender',nodeType:'extender',sources:['modem'],score:80},
  {ip:'192.168.1.73',mac:IPHONE,sources:['arp'],score:45},
  {ip:'192.168.1.19',mac:IPHONE,name:'iPhone',ssid:'Net-B',accessPointMac:EXT,sources:['modem'],score:80},
  {ip:'192.168.1.54',mac:TV,name:'TV',ssid:'Net-B',accessPointMac:EXT,sources:['modem','arp'],score:80}]};
let merged=mergeScanDeviceEntries(scan1.devices);
ok(merged.length===5,'duplicate MAC entries merged to 5');
const mi=merged.find(d=>d.mac===IPHONE);
ok(mi.ip==='192.168.1.19','modem .19 beats stale ARP .73');
ok(mi.ssid==='Net-B'&&mi.sources.includes('modem')&&mi.sources.includes('arp'),
  'second SSID + both sources kept');
let res=applyScanToDevices(devices,scan1,{identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'dev-'+Math.random()});
devices=res.devices;home={...home,lastScanAt:t1,gatewayMac:GW};
const iphone=devices.find(d=>d.mac===IPHONE);
ok(devices.filter(d=>d.mac===IPHONE).length===1,'no duplicate iPhone');
ok(iphone.ip==='192.168.1.19'&&iphone.prevIp==='192.168.1.73','IP .73 -> .19 by MAC');
ok(iphone.presence==='online'&&iphone.currentSsid==='Net-B','online on correct second network');
ok(iphone.approvalStatus==='approved','approval survives, no new pending');
let cls=classifyDevices(devices,home,Date.parse(t1)+60000);
ok(cls.counts.online===3&&cls.counts.idle===0,'clients online 3 (PC, iPhone, TV; extender separate)');
ok(cls.counts.extendersOnline===1&&cls.counts.gateway===1,'extender + modem outside clients');
ok(deviceAccessLabel(iphone,devices,home).includes('عبر الموسع'),'behind extender label');

// 2) العكس: قائمة المودم صفر/فاشلة وARP+ping يجدان الآيفون .19 —
//    يبقى تعمل الآن، والتشخيص صريح بما جُرّب والسبب والخطوة التالية.
const t2='2026-12-17T18:10:08.000Z';
const diagZero={scannedAt:t2,pcSsid:'Net-A',pcIp:'192.168.1.10',gatewayIp:'192.168.1.1',
  prefixLength:24,subnet:'192.168.1.0/24',mergedCount:3,
  sources:{modem:{count:0,ok:false,note:'panel-read-zero',pages:[
    {path:'/html/amp/wlanbasic/WlanBasic.asp',status:403,length:602,count:0,reason:'http-403'},
    {path:'/html/bbsp/common/GetLanUserDevInfo.asp',status:200,length:120,count:0,reason:'no-device-records-in-page'}]},
    neighbor:{count:2},arp:{count:3},ping:{count:2}}};
const scan2={...scan1,scannedAt:t2,scanDiagnostic:diagZero,devices:[
  {ip:'192.168.1.1',mac:GW,role:'gateway',sources:['arp'],score:100},
  {ip:'192.168.1.10',mac:PC,role:'this-pc',ssid:'Net-A',sources:['this-pc'],score:100},
  {ip:'192.168.1.19',mac:IPHONE,name:'iPhone',sources:['arp','neighbor'],score:100}]};
res=applyScanToDevices(devices,scan2,{identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'x'});
devices=res.devices;home={...home,lastScanAt:t2,lastScanDiagnostic:diagZero};
ok(devices.find(d=>d.mac===IPHONE).presence==='online','ARP/ping finds iPhone when modem list zero');
const dtxt=scanDiagnosticText(diagZero);
ok(dtxt.includes('GetLanUserDevInfo.asp')&&dtxt.includes('http-403'),'diagnostic lists tried pages + HTTP');
ok(dtxt.includes('الخطوة التالية')&&dtxt.includes('لا تدخل اسم شبكة'),'diagnostic next step, no manual entry');
ok(scanDiagnosticText(scan1.scanDiagnostic).includes('قائمة المودم 3'),'success diagnostic counts');

// 3) autoscan=8: المودم+6 عملاء+موسع، وآيفون معروف غاب عن هذا
//    المسح لكن دليله (رد قبل 3 دقائق، ظهور متكرر) داخل نافذة
//    10 دقائق فيبقى «يعمل الآن» بمصدره (1.19.24، لقطة حسين)،
//    لا «ظاهر دون رد»؛ وينتهي بعد النافذة في الخطوة 4.
const t3='2026-12-17T18:13:08.000Z';
const others=['31:22:33:44:55:01','31:22:33:44:55:02','31:22:33:44:55:03','31:22:33:44:55:04']
  .map((mac,i)=>({ip:'192.168.1.'+(30+i),mac,name:'dev'+i,sources:['arp','neighbor'],score:100,replied:true}));
const scan3={...scan1,scannedAt:t3,devices:[
  {ip:'192.168.1.1',mac:GW,role:'gateway',sources:['arp'],score:100},
  {ip:'192.168.1.10',mac:PC,role:'this-pc',ssid:'Net-A',sources:['this-pc'],score:100},
  {ip:'192.168.1.2',mac:EXT,name:'LivingRoom-Extender',role:'extender',sources:['arp'],score:45},
  {ip:'192.168.1.54',mac:TV,name:'TV',sources:['arp'],score:45},
  ...others]};
ok(scan3.devices.length===8,'fixture autoscan devices=8');
res=applyScanToDevices(devices,scan3,{identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'dev-'+Math.random()});
devices=res.devices;home={...home,lastScanAt:t3};
cls=classifyDevices(devices,home,Date.parse(t3)+30000);
ok(cls.counts.online===7,'portal online 7: autoscan 6 + iPhone fresh evidence (modem+extender outside)');
const idleIphone=devices.find(d=>d.mac===IPHONE);
ok(idleIphone.presence==='online'&&cls.online.some(d=>d.mac===IPHONE),
  'recently-seen iPhone absent from one scan stays online by fresh evidence');
ok(idlePresenceNote(idleIphone,home,Date.parse(t3)+30000).includes('يعمل الآن'),
  'presence note names the evidence source');
ok(canBlockDevice(idleIphone,home,Date.parse(t3)).ok===true,'online-by-evidence blockable by MAC');

// 4) MAC خاص متغير لنفس IP .19: جهاز جديد يعمل الآن بانتظار اعتماد،
//    القديم المسمى يبقى ساكناً — لا دمج خاطئ بـIP ولا نقل اعتماد/حظر.
const NEWPRIV='DE:70:4E:21:81:33';
const t4='2026-12-17T18:21:08.000Z'; // 11 دقيقة بعد آخر دليل آيفون: انتهت النافذة
const scan4={...scan3,scannedAt:t4,devices:[...scan3.devices,
  {ip:'192.168.1.19',mac:NEWPRIV,name:'',ssid:'Net-B',sources:['modem'],score:80}]};
res=applyScanToDevices(devices,scan4,{identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'dev-newpriv'});
devices=res.devices;home={...home,lastScanAt:t4};
const np=devices.find(d=>d.mac===NEWPRIV),old=devices.find(d=>d.mac===IPHONE);
ok(np&&np.presence==='online'&&np.ip==='192.168.1.19','rotated private MAC online at .19');
ok(np.approvalStatus==='pending','rotated MAC needs fresh approval, none inherited');
ok(old.presence==='idle'&&old.name==='آيفون حسين','named old iPhone idle after window, not merged by IP');
ok(deviceIdentity({mac:NEWPRIV}).randomizedMac===true,'private/randomized MAC recognised');
cls=classifyDevices(devices,home,Date.parse(t4)+30000);
ok(cls.counts.online===7&&cls.idle.some(d=>d.mac===IPHONE),'counts after rotation');

// 5) الطراز: لا فقدان لاحقة ولا تنزيل
ok(normalizeModemModel('Huawei LG8245X6-10','Huawei LG8245X6')==='Huawei LG8245X6-10','full model kept');
ok(normalizeModemModel('Huawei LG8245X6','Huawei LG8245X6-10')==='Huawei LG8245X6-10','no downgrade to short model');
ok(normalizeModemModel('Huawei LG8245X6','')==='Huawei LG8245X6','short only when nothing fuller known');

// 6) تهدئة اللوحة: backoff في المساعد، والتحديث اليدوي يجبر محاولة
ok(bat.includes('if($backoff){')&&bat.includes('-not $force'),'backoff skipped only when not forced');
ok(bat.includes('stale modem clients are never reused')||bat.includes('never reused as presence'),
  'stale modem clients not reused as presence');

console.log('1.19.24 multisource discovery OK ('+n+' checks)');
