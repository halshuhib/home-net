// حلقة دعم طراز المودم: تعرّف، رسالة صريحة، طلب للمدير دون تكرار،
// زر زائر قبل الاشتراك دون حساب أو كلمة مرور. فيكستشرات فقط.
const fs=require('fs'),assert=require('assert'),vm=require('vm');
const root=__dirname+'/..';
const html=fs.readFileSync(root+'/index.html','utf8');
const rules=fs.readFileSync(root+'/firestore.rules','utf8');
const agent=fs.readFileSync(root+'/assistant/home-agent.bat','utf8');
const checkBuf=fs.readFileSync(root+'/assistant/modem-check.bat');
const check=checkBuf.toString('utf8');

// زر بارز قبل الباقات/أزرار الاشتراك
const btn=html.indexOf('افحص دعم مودمك قبل الاشتراك');
assert(btn>-1,'visitor check button exists');
const plansAt=Math.max(html.indexOf('id="pricingCardsGrid"'),html.indexOf('اطلب الاشتراك'));
assert(btn<plansAt,'check button before plans/subscribe');
assert(html.includes('data-modem-check-open'),'button wired');
assert(html.includes('assistant/modem-check.bat'),'check file download');
assert(html.includes('أرسل طلب دعم هذا الطراز'),'visitor explicit consent button');
assert(html.includes('لن يُرسل تقرير طرازك لمدير البوابة إلا'),'visitor no-send without consent text');

// ملف الفحص: لا كلمة مرور، CRLF، بصمة قراءة فقط، نتيجة بالرابط
assert(!/Read-Host|Get-Credential|password/i.test(check.replace(/دون كلمة مرور|لا يطلب[^\n]*/g,'')),'check asks no password');
assert(check.includes('/index.asp')&&check.includes('LG8245X6-10'),'check fingerprints OptiXstar');
assert(check.includes('#modemcheck='),'check returns identity to portal');
assert(!/(?<!\r)\n/.test(check)&&check.endsWith('\r\n'),'check CRLF');

// المساعد: تعرّف دون بيانات اعتماد + أمر فحص دعم + هوية في الفحص
assert(agent.includes('function Get-ModemIdentity'),'agent identity fn');
assert(agent.includes("check_modem_support"),'agent support command');
assert(agent.includes('modemBrand=$mid.brand')&&agent.includes('modemSupport=$mid.supportLevel'),'scan carries identity');
const idFn=agent.slice(agent.indexOf('function Get-ModemIdentity'),agent.indexOf('# --- LG8245X6-10 Wi-Fi Filtering')) ;
assert(!/cred|password|Save-ModemCred/i.test(idFn.replace(/Never sends[^\n]*/,'')),'identity uses no credentials');

// منطق التصنيف والطلب من الكود المشترك نفسه
const shared=html.slice(html.indexOf('/* MODEM_SUPPORT_START'),html.indexOf('/* MODEM_SUPPORT_END */'));
const store={};let currentUser=null;const writes=[];
const fakeDb={collection(name){return{
  doc(id){return{
    async get(){return{exists:!!store[id],data:()=>store[id]};},
    async set(d){store[id]=Object.assign({},d);writes.push([name,id,d]);},
    async update(d){store[id]=Object.assign({},store[id],d);writes.push([name,id,d]);}};},
  async add(d){const id='n'+writes.length;store[id]=d;writes.push([name,id,d]);return{id};},
  where(){return{async get(){return{forEach(){}};}};}
};}};
const sandbox={console,localStorage:{_:{},getItem(k){return this._[k]||null;},setItem(k,v){this._[k]=v;}},
  document:{readyState:'complete',addEventListener(){},createElement(){return{style:{},setAttribute(){},querySelector(){return{};}};},body:{appendChild(){}}},
  location:{hash:'',pathname:'/',search:''},history:{replaceState(){}},
  firebase:{auth:()=>({currentUser,onAuthStateChanged(){}}),firestore:Object.assign(()=>fakeDb,
    {FieldValue:{serverTimestamp:()=>'TS'}})}};
sandbox.window=sandbox;vm.createContext(sandbox);vm.runInContext(shared,sandbox);
const MS=sandbox.window.ModemSupport;assert(MS,'ModemSupport exposed');

// 1) لا full غير مثبت: H155-381 معروف غير مثبت
let v=MS.classify({brand:'Huawei',model:'H155-381',gateway:'192.168.1.1'});
assert.strictEqual(v.category,'unknown');assert(v.text.includes('غير مثبت'));
// 2) LG8245X6-10 جزئي صريح، لا ادعاء حظر مثبت
v=MS.classify({brand:'Huawei',model:'LG8245X6-10',family:'OptiXstar',gateway:'192.168.1.1',supportLevel:'partial'});
assert.strictEqual(v.category,'unknown');
assert(v.text.includes('LG8245X6-10')&&v.text.includes('غير مثبت')&&v.text.includes('الشبكتين وخلف الموسع'));
assert(v.wont.includes('لا نعدك'));
// 3) معروف غير مدعوم بفيكستشر
v=MS.classify({brand:'TP-Link',model:'Archer C6',gateway:'192.168.0.1',supportLevel:'known-unsupported'});
assert.strictEqual(v.category,'unknown');
assert(v.text.includes('Archer C6')&&v.text.includes('غير مثبت')&&v.text.includes('لن تُحفظ كلمة مرور المودم'));
// 4) مجهول / لا يستجب: لا ادعاء معرفة
v=MS.classify({brand:'',model:'',gateway:'192.168.1.1',reachable:false});
assert.strictEqual(v.category,'unknown');assert(v.text.includes('لا ندّعي معرفته'));

(async()=>{
  // زائر دون موافقة: لا إرسال
  const un=MS.classify({brand:'TP-Link',model:'Archer C6',gateway:'192.168.0.1'});
  let r=await MS.submitRequest(un,{});
  assert.strictEqual(r.sent,false);assert.strictEqual(writes.length,0,'visitor no consent = no write');
  // زائر بموافقة صريحة ثم تكرار محلي
  r=await MS.submitRequest(un,{visitorConsent:true,source:'visitor-check'});
  assert.strictEqual(r.sent,true);
  const payload=writes[0][2];
  assert(!('password' in payload)&&!('username' in payload)&&!('ssid' in payload)&&!('mac' in payload),
    'payload has no credentials/ssid/mac');
  assert.strictEqual(payload.uid,'');assert.strictEqual(payload.status,'new');
  r=await MS.submitRequest(un,{visitorConsent:true,source:'visitor-check'});
  assert.strictEqual(r.reason,'duplicate-local');assert.strictEqual(writes.length,1,'visitor dedup');
  // مشترك: معرّف حتمي ومنع تكرار مع تحديث آخر ظهور
  currentUser={uid:'u1',email:'a@example.com'};
  r=await MS.submitRequest(un,{source:'agent-auto'});assert.strictEqual(r.sent,true);
  const id1=r.id;
  r=await MS.submitRequest(un,{source:'agent-auto'});
  assert.strictEqual(r.reason,'duplicate-updated');assert.strictEqual(r.id,id1);
  assert.strictEqual(store[id1].seenCount,2);
  // مالك اختبار: موسوم ولا يدخل عدّ العملاء
  currentUser={uid:'owner1',email:'halshuhiyb@gmail.com'};
  r=await MS.submitRequest(MS.classify({brand:'Huawei',model:'LG8245X6-10',family:'OptiXstar'}),{source:'agent-auto'});
  assert.strictEqual(store[r.id].isOwnerTest,true);
  const agg=MS.aggregate(Object.keys(store).map(id=>Object.assign({id},store[id])));
  const lg=agg.find(g=>g.model==='LG8245X6-10');
  assert.strictEqual(lg.subscriberCount,0,'owner test excluded from customer count');
  const arch=agg.find(g=>g.model==='Archer C6');
  assert.strictEqual(arch.subscriberCount,1,'one real subscriber counted');
  // واجهة مالك: حالات وأرشفة/استعادة
  const oh=MS.ownerHtml(Object.keys(store).map(id=>Object.assign({id},store[id])));
  for(const s of ['جديد','قيد التطوير','مدعوم','مؤرشف','أرشفة','طلب اختبار المالك','أول ظهور','آخر ظهور'])
    assert(oh.includes(s),'owner html: '+s);
  // تغيير الحالة لمدعوم ينشئ إشعاراً مرة واحدة للمشترك
  currentUser={uid:'owner1',email:'halshuhiyb@gmail.com'};
  await MS.setStatus(id1,'supported');
  const notifs=writes.filter(w=>w[0]==='notifications');
  assert.strictEqual(notifs.length,1,'supported notification created');
  assert.strictEqual(store[id1].status,'supported');assert(store[id1].notifiedAt,'notified marked');
  await MS.setStatus(id1,'supported');
  assert.strictEqual(writes.filter(w=>w[0]==='notifications').length,1,'no duplicate notification');

  // قواعد: عزل، حالة تطوير للمالك، لا حذف، حقول بيضاء بلا كلمة مرور
  const rr=rules.slice(rules.indexOf('function modemSupportCreateOk'));
  assert(rr.includes("d.supportLevel in ['known-unsupported','unknown','unsupported','partial']"));
  assert(rr.includes("d.source == 'visitor-check'"),'visitor only with consent source');
  assert(rr.includes("resource.data.get('uid', '') == request.auth.uid"),'subscriber reads own only');
  assert(rr.includes("in ['new','developing','supported','archived']"),'status lifecycle');
  assert(rr.includes('allow delete: if false'),'no delete');
  assert(!/'password'|'username'|'ssid'|'mac'/.test(rr.slice(0,rr.indexOf('match /routerRequests'))),
    'rules whitelist has no credential fields');
  console.log('modem support loop OK');
})().catch(e=>{console.error(e);process.exit(1);});
