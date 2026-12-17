// 1.19.24 / home-agent-17: لقطة حسين 2026-12-17 22:34 حرفياً.
// حِصن: blockProof=v1;list=readable;inList=1;filterEnabled=1;
// checkedAt=2026-12-17T19:33:39Z;clientAbsent=unknown;noReply=unknown
// ثم تأكيده: «الإنترنت يعمل والجهاز Online في لوحة المودم» على
// SSID5، MAC CE:1A:88:D6:B3:52، IP 192.168.1.19، LG8245X6-10.
// النتيجة الواجبة: مدرج لكنه يعمل/غير مثبت على SSID5 — لا مثبت،
// لا unknown غامض، لا سلسلة خام، لا «شغّل مساعد المنزل»، مع
// إعادة تحقق + إلغاء إدراج ومنع إعادة المحاولة العبثية.
// node tests/block-listed-but-working-test.js
const fs=require('fs'),assert=require('assert');
const h=fs.readFileSync(__dirname+'/../index.html','utf8');
const sw=fs.readFileSync(__dirname+'/../sw.js','utf8');
const bat=fs.readFileSync(__dirname+'/../assistant/home-agent.bat','utf8');
let n=0;const ok=(c,m)=>{assert(c,m);n++;};
ok(h.includes('APP_VERSION="1.19.24"'),'portal 1.19.24');
ok(sw.includes('home-net-v1.19.24'),'sw cache 1.19.24');
ok(h.includes('BLOCK_AGENT_MIN_VERSION=17'),'preflight agent16');
ok(bat.includes("agentVersion=(FsStr 'home-agent-17')"),'agent16 heartbeat');
ok(!bat.includes('home-agent-'+'15'),'no agent15 left in bat');

const m=h.match(/\/\*BLOCK_STATE_START[\s\S]*?\/\*BLOCK_STATE_END\*\//);
ok(m,'block state present');
global.window={};global.persist=()=>{};let seq=0;global.uid=p=>p+'_x'+(++seq);
const MAC='CE:1A:88:D6:B3:52';
global.S={devices:[],commands:[]};
eval(m[0].replace('const BLOCK_TIMEOUT_MS','global.BLOCK_TIMEOUT_MS'));
const t=Date.parse('2026-12-17T22:34:00+03:00');const iso=ms=>new Date(ms).toISOString();
const iphone=over=>Object.assign({id:'d1',name:'iPhone',mac:MAC,ip:'192.168.1.19',
  blocked:false,archived:false,ssidInterface:'SSID5',modemStatus:'Online',
  presence:'online',lastSeenAt:iso(t),lastReplyAt:iso(t),lastModemSeenAt:iso(t)},over||{});
const cmd=over=>Object.assign({id:'c1',type:'block_device',status:'failed',archived:false,
  createdAt:iso(t-60000),executedAt:iso(t),
  payload:{deviceId:'d1',mac:MAC,name:'iPhone',prevBlocked:false,ip:'192.168.1.19',ssidInterface:'SSID5'},
  result:'',evidence:''},over||{});

// 1) سلسلة حسين الخام حرفياً + Online: ترجمة عربية، لا خام، لا مساعد مطفأ
const raw='blockProof=v1;list=readable;inList=1;filterEnabled=1;checkedAt=2026-12-17T19:33:39Z;clientAbsent=unknown;noReply=unknown';
let pr=parseBlockProof(raw);
ok(pr.inList&&pr.filterEnabled&&pr.clientAbsent==='unknown'&&pr.noReply==='unknown','raw parsed');
let ar=blockProofArabic({evidence:raw});
ok(ar.includes('أُدرج في قائمة الحظر والفلترة مفعلة، لكن لم نتحقق من غيابه من عملاء المودم وعدم رده'),'exact arabic unconfirmed: '+ar);
ok(!/blockProof|clientAbsent|noReply=/.test(ar+evidenceDisplayText(raw)),'no raw chain shown');
// نفس السلسلة لكن الجهاز Online فعلياً في المسح = مدرج لكنه يعمل
let d=iphone({blockCheckAt:iso(t),blockListReadable:true,blockListed:true,
  blockFilterEnabled:true,blockClientsReadable:true,blockClientOnline:true,blockReplied:true});
let st=deviceBlockState(d,[cmd({evidence:raw,result:raw})],t);
ok(st.key==='failed'&&st.listedButWorking===true,'inList+filter+Online = listed but working');
ok(/مدرج في قائمة الحظر لكنه يعمل الآن على SSID5/.test(st.label),'label SSID5 explicit: '+st.label);
ok(/غير مثبت على هذه الشبكة/.test(st.label+st.detail),'unsupported/unproven explicit');
ok(!/شغّل مساعد المنزل/.test(st.detail),'never agent-off when it read the list');
ok(!/blockProof|clientAbsent=|noReply=/.test(st.label+st.detail),'no raw in state');
ok(st.canRecheck&&st.canRemoveListing,'recheck + remove listing offered');
S.devices=[d];S.commands=[cmd({evidence:raw})];reconcileBlockStates(t);
ok(d.blocked===false&&S.commands.length===1,'not blocked, audit kept, no closure spam');

// 2) دليل المساعد الجديد BLOCK_LISTED_BUT_WORKING
const evW='BLOCK_LISTED_BUT_WORKING mac='+MAC+' listReadable=1 listReadAt='+iso(t)
  +' inList=1 filterEnabled=1 clientsReadable=1 clientAbsent=0 clientState=online'
  +' clientStatus=Online ssidInterface=SSID5 noReply=0 replyState=replied attempts=3 list='+MAC;
st=deviceBlockState(iphone({}),[cmd({evidence:evW})],t);
ok(st.listedButWorking&&/SSID5/.test(st.label),'agent listed-working verdict');
ok(blockEvidenceProves(cmd({status:'done',evidence:evW}))===false,'listed-working never proves');
ok(!/BLOCK_|clientAbsent=/.test(evidenceDisplayText(evW)),'evidence translated');

// 3) BLOCK_UNCONFIRMED: unknown صريح بسبب، زرّان، لا مساعد مطفأ
const evU='BLOCK_UNCONFIRMED mac='+MAC+' listReadable=1 listReadAt='+iso(t)
  +' inList=1 filterEnabled=1 clientsReadable=0 clientAbsent=unknown clientState=unknown'
  +' ssidInterface=SSID5 noReply=unknown replyState=unknown attempts=3 list='+MAC;
st=deviceBlockState(iphone({presence:'idle',modemStatus:'',lastReplyAt:'',lastModemSeenAt:''}),
  [cmd({evidence:evU})],t);
ok(st.unconfirmed===true&&st.canRecheck&&st.canRemoveListing,'unconfirmed with both buttons');
ok(st.label.includes('أُدرج في قائمة الحظر والفلترة مفعلة، لكن لم نتحقق'),'unconfirmed label exact');
ok(!/شغّل مساعد المنزل/.test(st.detail),'unconfirmed: no agent-off claim');
// إعادة تحقق ثلاثية لاحقة ترقّيه مثبتاً وحده
d=iphone({presence:'idle',modemStatus:'Offline',lastReplyAt:'',lastModemSeenAt:'',
  blockCheckAt:iso(t+120000),blockListed:true,blockListedSsid1:true,blockListedSsid5:true,blockFilterEnabled:true,
  blockClientsReadable:true,blockClientOnline:false,blockReplied:false});
st=deviceBlockState(d,[cmd({evidence:evU})],t+120000);
ok(st.key==='blocked','full recheck promotes to proven');

// 4) مثبت ثلاثي حقيقي ما زال مثبتاً
const evP='BLOCK_VERIFIED mac='+MAC+' listReadable=1 listReadAt='+iso(t-5000)
  +' inList=1 filterEnabled=1 clientsReadable=1 clientAbsent=1 clientState=absent'
  +' ssidInterface=SSID5 noReply=1 replyState=no-reply attempts=1 scope=per-ssid-dual macIdentity=single-mac ssid1InList=1 ssid5InList=1 ssid1FilterEnabled=1 ssid5FilterEnabled=1 ssid1ClientsAbsent=1 ssid5ClientsAbsent=1 ssid1NoReply=1 ssid5NoReply=1'
  +' clientsAbsent=1 list='+MAC;
ok(blockEvidenceProves(cmd({status:'done',evidence:evP}))===true,'triple proof proves');

// 5) واجهة: زرّان + منع عبثي + لا خام في الأحداث/التنبيه
ok(h.includes('🔄 إعادة تحقق')&&h.includes('>إلغاء إدراج</button>'),'recheck+remove buttons in row');
ok(h.includes('لن نعيد نفس المحاولة العبثية'),'futile retry blocked in toggleBlock');
ok(h.includes('الحظر غير مثبت'),'disabled unsupported button label');
ok(!h.includes('" الدليل: "+esc(c.evidence)'),'events never raw evidence');
ok(!h.includes("cmd.evidence?' الدليل: '"),'toast never raw evidence');
ok(!h.includes('انتهى دون تنفيذ على المودم. شغّل مساعد المنزل على كمبيوتر متصل بشبكتك ثم أعد المحاولة.'),
  'generic agent-off event text removed');

// 6) مساعد 16: إعادة محاولة ثلاثية، عملاء POST + رد بنفس MAC دائماً
ok(bat.includes('foreach($waitSec in @(8,12,20))'),'triple-proof retries with waits');
ok(bat.includes('function Test-DeviceReplySameMac'),'same-MAC reply probe');
ok(bat.includes("state='unknown';reason='answered-neighbor-mac-unreadable'"),
  'neighbor-empty is unknown, not rounded to no-reply');
ok(bat.includes("$probeIp=$(if($clientIp){$clientIp}elseif($macX -eq $mac){$ip}else{''})"),
  'probe IP from modem client list for same MAC first');
ok(bat.includes('BLOCK_LISTED_BUT_WORKING')&&bat.includes('BLOCK_UNCONFIRMED'),
  'explicit verdicts emitted, entry kept');
ok(bat.includes("'/html/bbsp/common/GetLanUserDevInfo.asp';method='POST'"),
  'clients POST as proven for this modem');
ok(bat.includes('clientState=')&&bat.includes('ssidInterface='),'client state + SSID in evidence');
ok(!bat.includes("detail='ما زال الجهاز ظاهراً في قائمة عملاء المودم بحالة '"),
  'no early return on Online skipping reply leg');
console.log('block listed-but-working OK ('+n+' checks)');
