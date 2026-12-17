// 1.19.24 / home-agent-11: شبكتا مودم + موسع تُكشف تلقائياً، حظر MAC فقط.
// أسماء الشبكات هنا فيكستشر اختبار فقط — لا بذرة في كود الإنتاج.
const fs=require('fs'),assert=require('assert');
const root=__dirname+'/..';
const html=fs.readFileSync(root+'/index.html','utf8');
const bat=fs.readFileSync(root+'/assistant/home-agent.bat','utf8');
const sw=fs.readFileSync(root+'/sw.js','utf8');
let n=0;const ok=(c,m)=>{assert(c,m);n++;};

// إصدارات وحد قبول الحظر وعدم زرع أسماء
ok(html.includes('APP_VERSION="1.19.25"'),'portal 1.19.24');
ok(html.includes('assistant/home-agent.bat?v=1.19.25'),'fresh bat url');
ok(html.includes('assistant/modem-check.bat?v=1.19.25'),'fresh modem-check url');
ok(html.includes('BLOCK_AGENT_MIN_VERSION=17'),'block min agent 14 scope proof');
ok(bat.includes("agentVersion=(FsStr 'home-agent-17')"),'agent 12 heartbeat');
ok(sw.includes('home-net-v1.19.25'),'sw cache 1.19.24');
ok(!/Zain-[45]G/.test(html)&&!/Zain-[45]G/.test(bat),'no seeded network names in production');

// المساعد: كشف تلقائي، لا جيران netsh، بيانات محفوظة فقط، لا حظر IP
for(const k of ['netsh wlan show networks mode=bssid','Get-ModemSsidNetworks',
  'Get-OptiXstarSsids','ConvertFrom-OptiXstarWlanPage','secondSsidUnknown',
  'ssidNetworks','optixstar-wlan-page','no-saved-modem-credential',
  'never asked to type','accessPointMac','Wi-Fi Filtering per SSID'])
  ok(bat.includes(k),'agent: '+k);
ok(bat.includes('ولا نحظر بـIP أبداً'),'agent explicit no IP block');
ok(bat.includes('MAC only, never IP as identity'),'payload ip is probe only, block identity is MAC');
ok(bat.includes('extender/guest/ethernet/IPv6 not claimed until live test'),'honest filter scope');

// دوال نقية
const m=html.match(/\/\*DEVICE_PRESENCE_START[\s\S]*?\/\*DEVICE_PRESENCE_END\*\//);
ok(m,'presence block');eval(m[0]);
const idm=html.match(/\/\*DEVICE_IDENTITY_START\*\/([\s\S]*?)\/\*DEVICE_IDENTITY_END\*\//);
eval(idm[1]);

const GW='AA:BB:CC:DD:EE:01',EXT='AA:BB:CC:DD:EE:02',
  IPHONE='CE:1A:88:D6:B3:52',TAB='11:22:33:44:55:66',TV='22:33:44:55:66:77';
const t0='2026-12-17T17:40:00.000Z';
let devices=[
 {id:'dev-iphone',name:'آيفون',mac:IPHONE,ip:'192.168.1.73',source:'assistant',
  seenAt:t0,lastSeenAt:t0,approvalStatus:'approved',blocked:true,archived:false,memberId:'',
  currentSsid:'Zain-5G',ssid:'Zain-5G',accessPointMac:GW}];
let home={gatewayIp:'192.168.1.1',gatewayMac:GW,ssid:'Zain-5G',routerModel:'Huawei LG8245X6-10',lastScanAt:t0};

// مسح يكشف شبكتين وموسعاً وجهازاً خلفه وآخر مباشر وآخر مجهول النقطة،
// ونفس الآيفون مكرراً على الشبكتين في مسح واحد (لا تكرار ولا عد مزدوج)
const t1='2026-12-17T17:43:00.000Z';
const scan={ssid:'Zain-5G',ssids:['Zain-5G','Zain-4G'],
  ssidNetworks:[{name:'Zain-5G',band:'5GHz',status:'connected',source:'optixstar-wlan-page'},
                {name:'Zain-4G',band:'2.4GHz',status:'read-from-modem',source:'optixstar-wlan-page'}],
  secondSsidUnknown:false,gatewayIp:'192.168.1.1',gatewayMac:GW,
  modemBrand:'Huawei',modemModel:'LG8245X6-10',scannedAt:t1,devices:[
  {ip:'192.168.1.1',mac:GW,role:'gateway'},
  {ip:'192.168.1.2',mac:EXT,name:'LivingRoom-Extender',role:'extender',nodeType:'extender',sources:['modem'],score:80,modemListed:true},
  {ip:'192.168.1.19',mac:IPHONE,name:'iPhone',ssid:'Zain-5G',accessPointMac:EXT,sources:['modem'],score:80,modemListed:true},
  {ip:'192.168.1.19',mac:IPHONE,name:'iPhone',ssid:'Zain-4G',accessPointMac:GW,sources:['modem'],score:80,modemListed:true},
  {ip:'192.168.1.50',mac:TAB,name:'Tablet',ssid:'Zain-4G',accessPointMac:EXT,sources:['modem'],score:80,modemListed:true},
  {ip:'192.168.1.60',mac:TV,name:'TV',sources:['arp','neighbor'],score:100,replied:true}]};
let res=applyScanToDevices(devices,scan,{identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'dev-'+Math.random()});
devices=res.devices;home={...home,lastScanAt:t1,
  ssidNetworks:normalizeSsidNetworks(scan).networks,ssids:normalizeSsidNetworks(scan).ssids,
  secondSsidUnknown:false};
const iphones=devices.filter(d=>d.mac===IPHONE);
ok(iphones.length===1,'same MAC on both SSIDs = one device');
ok(iphones[0].ip==='192.168.1.19'&&iphones[0].prevIp==='192.168.1.73','IP .73 -> .19 by MAC');
ok(iphones[0].blocked===true,'blocked survives IP/network change');
ok(iphones[0].approvalStatus==='approved','approval survives, no new pending');
let cls=classifyDevices(devices,home,Date.parse(t1)+30000);
ok(cls.counts.online===3&&cls.counts.idle===0&&cls.counts.clients===3,'clients online 3');
ok(cls.counts.extenders===1&&cls.counts.extendersOnline===1,'extender counted separately');
ok(cls.counts.gateway===1,'modem outside client count');
const ext=devices.find(d=>d.mac===EXT);
ok(ext.isExtender&&ext.approvalStatus==='approved'&&ext.blocked===false,'extender infrastructure row');
ok(canBlockDevice(ext,home,Date.parse(t1)).code==='extender','extender has no block button logic');
ok(deviceNetworkLabel(devices.find(d=>d.mac===TAB))==='Zain-4G','second-network device label');
ok(deviceAccessLabel(devices.find(d=>d.mac===TAB),devices,home).includes('عبر الموسع'),'behind extender grouped label');
ok(deviceAccessLabel(devices.find(d=>d.mac===TV),devices,home)==='نقطة الاتصال غير معروفة','unknown access point honest');
ok(deviceNetworkLabel(devices.find(d=>d.mac===TV))==='غير معروفة','unknown network honest');
ok(canBlockDevice(iphones[0],home,Date.parse(t1),'unblock').ok===true,'unblock by MAC ok');
ok(canBlockDevice(devices.find(d=>d.mac===TAB),home,Date.parse(t1),'block').ok===true,'block behind extender by MAC ok');

// انتقال الآيفون: موسع/5G -> مودم/4G بنفس MAC، الحظر والاعتماد يصمدان
const t2='2026-12-17T17:54:00.000Z'; // بعد نافذة دليل TAB/TV فيصيران ساكنين
const scan2={...scan,scannedAt:t2,devices:[
  {ip:'192.168.1.1',mac:GW,role:'gateway'},
  {ip:'192.168.1.2',mac:EXT,name:'LivingRoom-Extender',role:'extender',sources:['modem'],score:80,modemListed:true},
  {ip:'192.168.1.88',mac:IPHONE,name:'iPhone',ssid:'Zain-4G',accessPointMac:GW,sources:['modem'],score:80,modemListed:true}]};
res=applyScanToDevices(devices,scan2,{identity:deviceIdentity,approvalFor:()=>'pending',newId:()=>'x'});
devices=res.devices;home={...home,lastScanAt:t2};
const ip2=devices.find(d=>d.mac===IPHONE);
ok(devices.filter(d=>d.mac===IPHONE).length===1,'transition creates no new device');
ok(ip2.currentSsid==='Zain-4G'&&ip2.prevSsid==='Zain-5G','SSID transition recorded');
ok(ip2.ip==='192.168.1.88'&&ip2.blocked===true&&ip2.approvalStatus==='approved','block+approval survive transition');
ok(deviceAccessLabel(ip2,devices,home)==='مباشرة على المودم','extender -> modem transition label');
cls=classifyDevices(devices,home,Date.parse(t2)+30000);
ok(cls.counts.online===1&&cls.counts.idle===2&&cls.counts.extendersOnline===1,'counters after transition');

// شبكة واحدة مقروءة: الثانية غير مقروءة صراحة، بلا اختراع
const one=normalizeSsidNetworks({ssid:'Zain-5G',ssids:['Zain-5G'],secondSsidUnknown:true});
ok(one.networks.length===1&&one.secondSsidUnknown===true,'one known + second unknown flag');
const both=normalizeSsidNetworks(scan);
ok(both.networks.length===2&&both.secondSsidUnknown===false,'both networks normalized');
ok(both.networks[0].band==='5GHz'&&both.networks[1].band==='2.4GHz','bands kept');

// غياب MAC: حظر وإلغاء معطلان بشرح، بلا fallback IP في أي مسار
const noMac={id:'dev-nomac',name:'يدوي',mac:'',ip:'192.168.1.99',presence:'online',
  lastSeenAt:t2,approvalStatus:'approved',blocked:false,archived:false};
const cbNo=canBlockDevice(noMac,home,Date.parse(t2),'block');
ok(cbNo.ok===false&&cbNo.code==='no_mac'&&/لا نحظر بـIP/.test(cbNo.reason),'no MAC disables block');
ok(canBlockDevice({...noMac,blocked:true},home,Date.parse(t2),'unblock').code==='no_mac','no MAC disables unblock too');
ok(html.includes('const macN=normMacP((payload||{}).mac)'),'queueCommand MAC gate');
ok(!/block_device[\s\S]{0,300}payload\.ip/.test(html),'portal never queues IP block');

// صف المودم وصفوف بسيطة: اسمان، موسع، تقني داخل التوسيع، لا إدخال SSID
global.esc=v=>String(v==null?'':v).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/"/g,'&quot;');
global.activeOnly=l=>(l||[]).filter(x=>!x.archived);
global.currentHomeAgent=()=>({agentStatus:'running',desiredState:'running',ssid:'Zain-5G',
  gatewayIp:'192.168.1.1',lastSeenAt:new Date().toISOString()});
global.agentHeartbeatMs=a=>a?Date.parse(a.lastSeenAt):0;
global.fmtSeenAt=v=>v||'--';
global.pendingCmdForDevice=()=>null;
global.memberOptions=()=>'<option value="">غير مصنف</option>';
global.deviceUsageGB=()=>'--';
global.S={devices,members:[],homes:[home],commands:[]};
const bsSeg=html.match(/\/\*BLOCK_STATE_START[\s\S]*?\/\*BLOCK_STATE_END\*\//)[0];
global.window={};global.persist=()=>{};global.uid=p=>p+'_x';
eval(bsSeg.replace('const BLOCK_TIMEOUT_MS','global.BLOCK_TIMEOUT_MS').replace('const BLOCK_VERIFY_GRACE_MS','global.BLOCK_VERIFY_GRACE_MS'));
const rowsSeg=html.slice(html.indexOf('function modemRowHtml'),html.indexOf('function filterDeviceRows'));
eval(rowsSeg);
cls=classifyDevices(devices,home,Date.parse(t2)+30000);
const modemHtml=modemRowHtml(cls);
ok(modemHtml.includes('Zain-5G')&&modemHtml.includes('Zain-4G'),'modem row shows both discovered networks');
ok(modemHtml.includes('موسعات الشبكة المكشوفة: 1'),'modem row extender count');
const homeOne={...home,ssidNetworks:one.networks,ssids:one.ssids,secondSsidUnknown:true};
global.S={devices,members:[],homes:[homeOne],commands:[]};
ok(modemRowHtml(cls).includes('الشبكة الثانية: -- غير مقروءة بعد'),'second unread explicit in modem row');
ok(modemRowHtml(cls).includes('لا تدخل اسمها بنفسك'),'next step without asking customer for name');
global.S={devices,members:[],homes:[home],commands:[]};
const devHtml=deviceRowHtml(ip2,'online',home);
ok(devHtml.includes('شبكته الحالية: <strong>Zain-4G</strong>'),'device row current network');
ok(devHtml.includes('مباشرة على المودم'),'device row access point');
ok(devHtml.includes('تفاصيل تقنية'),'technical details folded');
ok(devHtml.indexOf('تفاصيل تقنية')<devHtml.indexOf('MAC (الهوية'),'MAC inside technical fold');
ok(devHtml.includes('فشل الحظر')&&devHtml.includes('🚫 حظر الجهاز'),'legacy unproven block is explicit failure with clear block button, not fake blocked');
const extHtml=extenderRowHtml(cls.extenders[0],cls,home);
ok(extHtml.includes('موسع شبكة')&&extHtml.includes('لا زر حظر'),'extender row distinct, no block');
// تبسيط: حالة واحدة وخطوات فقط قبل الربط، تحذير قبل الحظر، لا حقل SSID
// يدوي في مسار شبكتي وأجهزتي/صفوف الأجهزة
const simpleSeg=html.slice(html.indexOf('function devicesSectionsHtml'),html.indexOf('function navGroupsHtml'));
ok(!/h_ssid|hn_ssid|g_ssid/.test(simpleSeg),'no manual SSID input in simple devices path');
ok(simpleSeg.includes('بحث وتفاصيل المسح (متقدم)'),'search/scan details folded advanced');
ok(html.includes('⚠️ حظر «')&&html.includes('confirmAsync(warn)'),'warning before block with cancel');
ok(html.includes('شبكتاك وموسعاتك وأجهزتك أسفل، وتُكشف وتتحدث تلقائياً'),'one clear linked status');

console.log('1.19.24 dual-ssid + extender + MAC-only OK ('+n+' checks)');
