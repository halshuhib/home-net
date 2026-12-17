// قبول مرحلة السعودية والخليج الأولى 1.19.24/home-agent-17:
// عقد قدرات ثلاثي الحالات، مصفوفة P0 غير مثبتة، LG نطاق جزئي،
// فحص دعم دون كلمة مرور، خدمات مشتركة، لا full غير مثبت.
// node tests/saudi-gulf-phase1-test.js
const fs=require('fs'),assert=require('assert');
const root=__dirname+'/..';
const html=fs.readFileSync(root+'/index.html','utf8');
const bat=fs.readFileSync(root+'/assistant/home-agent.bat','utf8');
const check=fs.readFileSync(root+'/assistant/modem-check.bat','utf8');
const rules=fs.readFileSync(root+'/firestore.rules','utf8');
let n=0;const ok=(c,m)=>{assert(c,m);n++;};

// إصدارات
ok(html.includes('APP_VERSION="1.19.24"'),'portal 1.19.24');
ok(bat.includes("agentVersion=(FsStr 'home-agent-17')"),'agent 17');
ok(html.includes('BLOCK_AGENT_MIN_VERSION=17'),'block min 17');

// عقد القدرات من كتلة PURE
const pure=html.match(/\/\*PURE-BEGIN[\s\S]*?\*\/([\s\S]*?)\/\*PURE-END\*\//);
ok(pure,'PURE block');
const api=new Function(pure[1]+`;return {ADAPTER_CAPABILITIES,P0_MODEM_MODELS,
  normalizeAdapterCapability,adapterCapabilityFor,normalizeSupportLevel,
  sharedServicesCatalog,checkRouterCompatibility,DEFAULT_SUPPORTED_ROUTERS,
  SUPPORT_STATE_LABELS};`)();
const caps=api.ADAPTER_CAPABILITIES;
ok(caps.every(c=>['supported-proven','known-unsupported','unknown'].includes(c.supportState)),'three states only');
ok(!caps.some(c=>c.supportState==='supported-proven'),'no proven model yet, honestly');
for(const m of ['LG8245X6','DG8245W2','DG8245V','HG8245Q','HG8245T','HG8245W5','G-240W-B','I-240W-A','H155-381','H155-382','H155-383'])
  ok(api.P0_MODEM_MODELS.some(p=>p[1]===m),'P0 '+m);
ok(api.P0_MODEM_MODELS.every(p=>{const c=caps.find(x=>x.model===p[1]);return c&&c.supportState==='unknown'&&c.effect==='unproven'&&c.disconnect==='unproven';}),'P0 all unproven');
const lgG=caps.find(c=>c.model==='LG8245X6-10'&&c.scope==='global');
const lgP=caps.find(c=>c.model==='LG8245X6-10'&&c.scope==='per-ssid');
ok(lgG.supportState==='known-unsupported'&&lgG.firmware==='V500R022C10SPC200','LG global known-unsupported');
ok(lgP.supportState==='unknown'&&lgP.partialScope.includes('SSID5'),'LG per-ssid partial unknown');
ok(api.adapterCapabilityFor({brand:'Huawei',model:'LG8245X6'}).supportState==='unknown','LG8245X6 != LG8245X6-10');
ok(api.adapterCapabilityFor({brand:'Huawei',model:'LG8245X6-10',firmware:'V999'}).supportState==='unknown','firmware mismatch downgrades');
ok(api.normalizeSupportLevel('full',{model:'H155-381'})==='unknown','legacy full -> unknown');
ok(api.normalizeSupportLevel('supported-proven',{model:'H155-381'})==='unknown','unproven cannot claim proven');
const bad=api.normalizeAdapterCapability({vendor:'X',model:'Y',scope:'per-ssid',effect:'unproven',disconnect:'immediate',supportState:'supported-proven'});
ok(bad.supportState==='unknown','proven+unproven effect downgraded');
ok(api.checkRouterCompatibility({brand:'Huawei',model:'H155-381'}).level==='unknown','compat unknown');
ok(!JSON.stringify(api.DEFAULT_SUPPORTED_ROUTERS).includes('"full"'),'no full in defaults');

// خدمات مشتركة
const svc=api.sharedServicesCatalog(lgP);
ok(svc.length>=9,'shared services catalog');
ok(svc.some(s=>s.adapterDependent&&/حظر/.test(s.label)),'block adapter-dependent');
ok(svc.filter(s=>!s.adapterDependent).every(s=>s.available),'shared available for all');
ok(html.includes('sharedServicesHtml')&&html.includes('exportSharedReportCsv'),'shared card + export');
ok(html.includes('لا سرعة كل جهاز ولا سرعة المودم التعاقدية'),'speed limits explicit');

// فحص دعم دون كلمة مرور ولا full
ok(!/level='full'|level="full"|FULL_MODELS/.test(html+bat+check),'no full anywhere');
for(const m of ['DG8245W2','HG8245W5','G-240W-B','I-240W-A','H155-382','H155-383'])
  ok(check.includes(m)&&bat.includes(m),'P0 fingerprint '+m);
ok(check.includes('firmware=$firmware')&&check.includes('topology=$topology'),'check fingerprint payload');
ok(!/Read-Host|Get-Credential/.test(check),'check asks no password');
ok(html.includes('افحص دعم مودمك قبل الاشتراك'),'visitor check button');
ok(rules.includes("'accountRole'")&&rules.includes("'topology'"),'rules whitelist fingerprint');
ok(rules.includes("['known-unsupported','unknown','unsupported','partial']"),'rules three-state levels');

// محول LG: اكتشاف، بوابات، قاعدتان، إثبات لكل SSID، تراجع
for(const s of ['function Find-OptiXstarWifiFiltering','function Get-WifiFilteringMapping',
  'function Invoke-OptiXstarWifiFiltering','V500R022C10SPC200','scope=per-ssid-dual',
  'ssid1InList=','ssid5ClientsAbsent=','ssid5NoReply=','addedSsid1','macIdentity='])
  ok(bat.includes(s),'agent '+s);
for(const s of ['function Invoke-HuaweiMacFilter','function Invoke-ZteMacFilter',
  '/html/bbsp/macfilter/','api/wlan/mac-filter','goform_set_cmd_process'])
  ok(!bat.includes(s),'removed '+s);
ok(html.includes('scope=per-ssid-dual')||html.includes("'per-ssid-dual'"),'portal dual scope');
console.log('saudi-gulf phase1 OK ('+n+' checks)');
