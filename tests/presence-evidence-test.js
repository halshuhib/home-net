// 1.19.24 / home-agent-17: حضور صادق بسيط (سياسة موحدة مع حِصن).
// لقطة حسين حرفياً: آيفون يستخدمه فعلياً على Zain-5G ظهر «ظاهر في
// الشبكة دون رد» لا يعمل الآن؛ MAC CE:1A:88:D6:B3:52، IP ‏192.168.1.19،
// آخر ظهور قبل دقيقة 21:32:33، آخر رد فعلي/قائمة مودم 21:29:12،
// مصادر آخر مسح ARP وذاكرة جيران، مرات الظهور 14، معتمد،
// الشبكة ونقطة الاتصال غير معروفة. المطلوب: يعمل الآن مع ذكر المصدر،
// دون ادعاء SSID غير مقروء؛ «دون رد» للقديم/الوحيد غير المؤكد فقط.
const fs=require('fs'),assert=require('assert');
const root=__dirname+'/..';
const html=fs.readFileSync(root+'/index.html','utf8');
const bat=fs.readFileSync(root+'/assistant/home-agent.bat','utf8');
const sw=fs.readFileSync(root+'/sw.js','utf8');
let n=0;const ok=(c,m)=>{assert(c,m);n++;};

ok(html.includes('APP_VERSION="1.19.24"'),'portal 1.19.24');
ok(html.includes('assistant/home-agent.bat?v=1.19.24'),'fresh bat url');
ok(bat.includes("agentVersion=(FsStr 'home-agent-17')"),'agent 13 heartbeat');
ok(sw.includes('home-net-v1.19.24'),'sw cache bumped');
ok(html.includes('SCAN_FRESH_MS=10*60*1000'),'freshness 10 minutes kept');
ok(!/Zain-[45]G/.test(html)&&!/Zain-[45]G/.test(bat),'no seeded network names in production');
// المساعد يرسل دليلاً صريحاً لا نقاطاً فقط
for(const k of ['replied=[bool]$responded.ContainsKey($ip)','neighborState=$state',
  'modemListed=($sc -ge 80)','neighborState=[string]$d.neighborState',
  "if($d.sources -notcontains 'ping')"])
  ok(bat.includes(k),'agent evidence: '+k);

const m=html.match(/\/\*DEVICE_PRESENCE_START[\s\S]*?\/\*DEVICE_PRESENCE_END\*\//);
ok(m,'presence block');eval(m[0]);
const idm=html.match(/\/\*DEVICE_IDENTITY_START\*\/([\s\S]*?)\/\*DEVICE_IDENTITY_END\*\//);
eval(idm[1]);

const MAC='CE:1A:88:D6:B3:52',GW='AA:BB:CC:DD:EE:01';
// 21:33:33 الرياض = 18:33:33Z (دقيقة بعد آخر ظهور 21:32:33)
const now=Date.parse('2026-12-17T18:33:33.000Z');
const shot={id:'dev-iphone',name:'آيفون حسين',mac:MAC,ip:'192.168.1.19',
  approvalStatus:'approved',blocked:false,archived:false,memberId:'',
  presence:'idle',sources:['arp','neighbor'],seenCount:14,
  lastSeenAt:'2026-12-17T18:32:33.000Z',seenAt:'2026-12-17T18:32:33.000Z',
  lastReplyAt:'2026-12-17T18:29:12.000Z',
  lastModemSeenAt:'2026-12-17T18:29:12.000Z',
  currentSsid:'',ssid:'',networkSsid:'',accessPointMac:''};
let home={gatewayIp:'192.168.1.1',gatewayMac:GW,lastScanAt:'2026-12-17T18:32:33.000Z'};

// 1) اللقطة حرفياً تنتقل إلى يعمل الآن مع ذكر المصدر
let ev=presenceEvidence(shot,now);
ok(ev.online===true,'screenshot iPhone online, not no-reply');
ok(/رد فعلي|قائمة أجهزة المودم/.test(ev.label),'online label names source: '+ev.label);
let cls=classifyDevices([shot],home,now);
ok(cls.counts.online===1&&cls.counts.idle===0,'classify: 1 online 0 idle');
ok(deviceNetworkLabel(shot)==='غير معروفة','no unread SSID claimed');
ok(deviceAccessLabel(shot,[shot],home)==='نقطة الاتصال غير معروفة','access point stays unknown');
ok(canBlockDevice(shot,home,now).ok===true,'online by evidence is blockable by MAC');

// 2) حتى بلا رد/مودم مسجلين: ARP+جيران حديث متكرر (14 مرة، قبل دقيقة) يعمل الآن
const weakOnly={...shot,lastReplyAt:'',lastModemSeenAt:''};
ev=presenceEvidence(weakOnly,now);
ok(ev.online===true&&ev.basis==='arp-neighbor','repeated recent ARP/neighbor online');
ok(ev.label.includes('ARP/ذاكرة الجيران')&&ev.label.includes('دون رد ping مباشر'),
  'weak online label honest about no direct reply');

// 3) غياب مسح واحد بعد دقيقة لا يُسكت الدليل الحديث المتكرر
let res=applyScanToDevices([weakOnly],{gatewayMac:GW,
  scannedAt:'2026-12-17T18:33:33.000Z',devices:[
  {ip:'192.168.1.1',mac:GW,role:'gateway',sources:['arp'],score:100}]},
  {identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'x'});
ok(res.devices.find(d=>d.mac===MAC).presence==='online',
  'absent from one scan, fresh repeated evidence stays online');
ok(res.online===1&&res.idle===0,'counts keep it online');

// 4) حدود تمنع إحياء غائب قديم: بعد 10 دقائق من آخر دليل = دون رد/ساكن
const later=Date.parse('2026-12-17T18:43:34.000Z'); // 11 دقيقة بعد آخر ظهور
ev=presenceEvidence(weakOnly,later);
ok(ev.online===false&&ev.basis==='stale','old repeated evidence expires, no revival');
ok(ev.label.includes('ظاهر دون رد')&&ev.label.includes('قديم'),'stale label is no-reply old');
cls=classifyDevices([{...weakOnly,presence:'online'}],
  {...home,lastScanAt:'2026-12-17T18:43:00.000Z'},later);
ok(cls.counts.online===0&&cls.counts.idle===1,
  'stored online flag + fresh other scan does not revive old absent');
ok(canBlockDevice(weakOnly,home,later).ok===false,'expired evidence not blockable');
// بالضبط عند حد 10 دقائق ما زال حديثاً، وبعده بثانية ينتهي
ok(presenceEvidence(weakOnly,Date.parse('2026-12-17T18:42:33.000Z')).online===true,
  'exactly 10 minutes still fresh');
ok(presenceEvidence(weakOnly,Date.parse('2026-12-17T18:42:34.000Z')).online===false,
  '10 minutes + 1s expired');
// مسح غياب بعد انتهاء النافذة يُسكته فعلاً
res=applyScanToDevices([{...weakOnly,presence:'online'}],{gatewayMac:GW,
  scannedAt:'2026-12-17T18:45:00.000Z',devices:[
  {ip:'192.168.1.1',mac:GW,role:'gateway',sources:['arp'],score:100}]},
  {identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'x'});
ok(res.devices.find(d=>d.mac===MAC).presence==='idle'&&res.idle===1,
  'absent scan after window marks idle once');

// 5) ظهور وحيد ضعيف حديث = ظاهر دون رد غير مؤكد، وتكراره ينتقل ليعمل
const single={...weakOnly,seenCount:1};
ev=presenceEvidence(single,now);
ok(ev.online===false&&ev.basis==='single'&&ev.unconfirmed===true,
  'single weak sighting unconfirmed');
ok(ev.label.includes('ظاهر دون رد')&&ev.label.includes('وحيد'),'single label honest');
res=applyScanToDevices([single],{gatewayMac:GW,
  scannedAt:'2026-12-17T18:34:33.000Z',devices:[
  {ip:'192.168.1.1',mac:GW,role:'gateway',sources:['arp'],score:100},
  {ip:'192.168.1.19',mac:MAC,sources:['arp','neighbor'],score:55,
   replied:false,neighborState:'Stale'}]},
  {identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'x'});
const repeated=res.devices.find(d=>d.mac===MAC);
ok(repeated.seenCount===2&&repeated.presence==='online'&&
  repeated.presenceBasis==='arp-neighbor','second weak sighting transitions to online');
ok(!repeated.currentSsid,'weak sighting claims no SSID');

// 6) جهاز جديد: رد فعلي وحيد أو قائمة مودم وحيدة = يعمل فوراً؛
//    ARP وحيد جديد = دون رد بانتظار التكرار (والاعتماد مستقل)
const t='2026-12-17T18:35:00.000Z';
const mk=dev=>applyScanToDevices([],{gatewayMac:GW,scannedAt:t,devices:[
  {ip:'192.168.1.1',mac:GW,role:'gateway',sources:['arp'],score:100},dev]},
  {identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'dev-new'})
  .devices.find(d=>d.mac===dev.mac);
let d1=mk({ip:'192.168.1.19',mac:MAC,sources:['arp','neighbor'],score:100,replied:true});
ok(d1.presence==='online'&&d1.lastReplyAt===t&&d1.presenceBasis==='reply',
  'new device with actual reply online immediately');
let d2=mk({ip:'192.168.1.19',mac:MAC,sources:['modem'],score:80,modemListed:true});
ok(d2.presence==='online'&&d2.lastModemSeenAt===t&&d2.presenceBasis==='modem',
  'new device in modem list online immediately');
let d3=mk({ip:'192.168.1.19',mac:MAC,sources:['arp'],score:45,replied:false});
ok(d3.presence==='idle'&&d3.presenceBasis==='single'&&d3.approvalStatus==='pending',
  'new single ARP-only device unconfirmed pending');
// توافق home-agent-12: score فقط بلا حقول صريحة
let d4=mk({ip:'192.168.1.19',mac:MAC,sources:['arp','neighbor'],score:100});
ok(d4.presence==='online'&&d4.lastReplyAt===t,'agent-12 score100 arp/neighbor = reply');
let d5=mk({ip:'192.168.1.19',mac:MAC,sources:['modem'],score:40});
ok(d5.presence==='idle'&&d5.presenceBasis==='single',
  'modem record without confirmed status single = unconfirmed, not claimed online');
// جيران Reachable قوي، Stale ضعيف
let d6=mk({ip:'192.168.1.19',mac:MAC,sources:['neighbor'],score:85,neighborState:'Reachable'});
ok(d6.presence==='online','neighbor Reachable strong online');

// 7) مستقبل بعيد لا يُحيي، ولا دليل = ساكن صريح
ok(presenceEvidence({...weakOnly,lastSeenAt:'2026-12-17T20:32:33.000Z'},now).online===false,
  'far-future timestamp not trusted');
ok(presenceEvidence({mac:MAC},now).label.includes('لا دليل حضور'),'no evidence explicit idle');

// 8) العرض: شارة دون رد للغير مؤكد فقط، وذكر المصدر وآخر رد/مودم
for(const k of ['ظاهر دون رد','آخر رد فعلي','آخر ظهور في قائمة المودم',
  'ARP/ذاكرة الجيران','لا نخمّنها'])
  ok(html.includes(k),'UI: '+k);

console.log('1.19.24 presence evidence OK ('+n+' checks)');
