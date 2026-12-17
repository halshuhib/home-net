// 1.19.24 / home-agent-17: حالة حظر واحدة صادقة — لا «مطلوب حظره» غامضة.
// سيناريو لقطة حسين: آيفون يعمل الآن على Zain-5G ‏(192.168.1.19،
// MAC ‏CE:1A:88:D6:B3:52 خاص/محلي) وبطاقته تقول مطلوب حظره والشبكة
// تعمل رغم الحظر. + حظر شبكة ثانية وخلف موسع بدليل قائمة المودم
// وانقطاع فعلي، وفشل مهلة ورجوع، وإغلاق قديم مع بقاء التدقيق.
// node tests/block-state-scope-test.js
const fs = require('fs'), assert = require('assert');
const h = fs.readFileSync(__dirname + '/../index.html', 'utf8');
const sw = fs.readFileSync(__dirname + '/../sw.js', 'utf8');
const bat = fs.readFileSync(__dirname + '/../assistant/home-agent.bat', 'utf8');
let n = 0; const ok = (c, m) => { assert(c, m); n++; };

ok(h.includes('APP_VERSION="1.19.24"'), 'portal 1.19.24');
ok(h.includes('assistant/home-agent.bat?v=1.19.24'), 'fresh bat url');
ok(sw.includes('home-net-v1.19.24'), 'sw cache bumped');
ok(!h.includes('محظور/مطلوب حظره'), 'ambiguous badge gone');
ok(!h.includes('مطلوب حظره على MAC — الحظر غير مؤكد التنفيذ'), 'ambiguous alert gone');

const m = h.match(/\/\*BLOCK_STATE_START[\s\S]*?\/\*BLOCK_STATE_END\*\//);
ok(m, 'block state helper block present');
global.window = {};
let persisted = [];
global.persist = k => persisted.push(k);
let uidSeq = 0; global.uid = p => p + '_t' + (++uidSeq);
const MAC = 'CE:1A:88:D6:B3:52';
global.S = { devices: [], commands: [] };
eval(m[0].replace('const BLOCK_TIMEOUT_MS','global.BLOCK_TIMEOUT_MS'));

const t0 = Date.parse('2026-12-17T22:05:00+03:00');
const iso = ms => new Date(ms).toISOString();
const iphone = over => Object.assign({
  id: 'd1', name: 'iPhone', mac: MAC, ip: '192.168.1.19',
  currentSsid: 'Zain-5G', blocked: true, archived: false,
  approvalStatus: 'approved', lastSeenAt: iso(t0), lastReplyAt: iso(t0),
  lastModemSeenAt: iso(t0), seenCount: 14
}, over || {});

// 1) لقطة حسين: blocked=true بلا أي أمر/دليل قائمة مودم، والجهاز يعمل.
//    يجب أن تُغلق كفشل صريح بسبب وخطوة تالية، ويرجع غير محظور،
//    ويبقى سجل تدقيق (لا حذف)، ولا تتكرر الإغلاقة.
S.devices = [iphone()]; S.commands = [];
let st = deviceBlockState(S.devices[0], S.commands, t0);
ok(st.key === 'failed', 'legacy unconfirmed is failed, not blocked: ' + st.key);
ok(/غير مؤكد|لا دليل/.test(st.detail), 'failure reason explicit');
ok(/الخطوة التالية/.test(st.detail), 'next step explicit');
ok(reconcileBlockStates(t0) === true, 'reconcile closes legacy');
ok(S.devices[0].blocked === false, 'device back to unblocked');
ok(S.commands.length === 1 && S.commands[0].status === 'failed'
  && S.commands[0].archived === false, 'audit closure kept, not deleted');
ok(reconcileBlockStates(t0 + 1000) === false && S.commands.length === 1,
  'closure idempotent, no duplicate audit spam');
st = deviceBlockState(S.devices[0], S.commands, t0 + 1000);
ok(st.key === 'failed', 'still one clear failed state after closure');

// MAC خاص/محلي (CE) يُكشف للتحذير: قد يختلف بين الشبكتين
ok(isPrivateMac(MAC) === true, 'CE locally-administered MAC detected');
ok(isPrivateMac('A4:83:E7:00:11:22') === false, 'global MAC not private');

// 2) قيد التنفيذ: وقت ومهلة، والجهاز لا يُقلب محظوراً قبل الدليل
const pend = { id: 'c1', type: 'block_device', status: 'pending', archived: false,
  createdAt: iso(t0), deadlineAt: t0 + BLOCK_TIMEOUT_MS,
  payload: { deviceId: 'd1', mac: MAC, name: 'iPhone', prevBlocked: false,
    ssid: 'Zain-5G', ip: '192.168.1.19' }, result: '', evidence: '' };
S.devices = [iphone({ blocked: false })]; S.commands = [pend];
st = deviceBlockState(S.devices[0], S.commands, t0 + 5000);
ok(st.key === 'pending' && st.deadlineAt === pend.deadlineAt, 'pending with deadline');
ok(/قيد التنفيذ/.test(st.label) && /ثانية/.test(st.detail), 'pending label+countdown');

// 3) فشل مهلة ورجوع تلقائي مع بقاء التدقيق
ok(reconcileBlockStates(t0 + BLOCK_TIMEOUT_MS + 1) === true, 'timeout reconciled');
ok(pend.status === 'failed' && pend.archived === false, 'timed-out request closed, audit kept');
ok(S.devices[0].blocked === false, 'auto-revert to prior state');
ok(/مهلة/.test(pend.result) && /الخطوة التالية/.test(pend.result), 'timeout reason+next');
ok(/رجع الجهاز تلقائياً/.test(pend.result), 'revert noted in audit');

// 4) حظر مثبت: دليل قائمة مودم + نطاق (شبكة ثانية) + انقطاع فعلي
const ev2 = 'BLOCK_VERIFIED mac=' + MAC + ' scope=per-ssid-dual macIdentity=single-mac ssid1InList=1 ssid5InList=1 ssid1FilterEnabled=1 ssid5FilterEnabled=1 ssid1ClientsAbsent=1 ssid5ClientsAbsent=1 ssid1NoReply=1 ssid5NoReply=1 listReadable=1 listReadAt=' + iso(t0 + 19000) + ' clientsReadable=1 clientsAbsent=1 noReply=1 ssidBefore=Zain-5G apBefore=modem list=' + MAC;
const done2 = { id: 'c2', type: 'block_device', status: 'done', archived: false,
  createdAt: iso(t0), executedAt: iso(t0 + 20000), deadlineAt: t0 + BLOCK_TIMEOUT_MS,
  payload: { deviceId: 'd1', mac: MAC, name: 'iPhone', prevBlocked: false, ssid: 'Zain-5G' },
  result: 'حُظر فعلياً', evidence: ev2 };
ok(blockEvidenceProves(done2) === true, 'structured evidence proves block');
S.devices = [iphone({ blocked: false, lastReplyAt: iso(t0), lastModemSeenAt: iso(t0) })];
S.commands = [done2];
reconcileBlockStates(t0 + 30000);
ok(S.devices[0].blocked === true, 'proven block sets blocked');
st = deviceBlockState(S.devices[0], S.commands, t0 + 30000);
ok(st.key === 'blocked' && /مثبت بقائمة المودم/.test(st.label), 'one clear blocked state');

// 5) تناقض حي: مثبت ثم الجهاز يعمل بنفس MAC بعد فترة سماح (نطاق/موسع/خاص)
//    => فشل صريح لا «محظور» كاذب، وتدقيق إغلاق دون حذف الأمر الأصلي
S.devices[0].lastReplyAt = iso(t0 + 21000); // فوراً بعد الإثبات، بلا مهلة سماح
S.devices[0].lastSeenAt = S.devices[0].lastReplyAt;
st = deviceBlockState(S.devices[0], S.commands, t0 + 30000);
ok(st.key === 'failed' && /يعمل|الشبكة تعمل/.test(st.detail), 'contradiction is explicit failure');
reconcileBlockStates(t0 + 30000);
ok(S.devices[0].blocked === false, 'contradiction reverts blocked flag');
ok(S.commands.some(c => c.id === 'c2' && c.status === 'done'), 'original audit kept');
ok(!S.commands.some(c => c.closureFor === 'c2'), 'reversible invalidation: no closure blocking re-proof');
ok(/يعمل/.test(S.devices[0].blockProofInvalidatedReason || ''), 'invalidation reason recorded');

// 6) خلف موسع: دليل انقطاع فعلي عبر الموسع يثبت، وبلا دليل نطاق لا يثبت
const evExt = 'BLOCK_VERIFIED mac=' + MAC + ' scope=per-ssid-dual macIdentity=single-mac ssid1InList=1 ssid5InList=1 ssid1FilterEnabled=1 ssid5FilterEnabled=1 ssid1ClientsAbsent=1 ssid5ClientsAbsent=1 ssid1NoReply=1 ssid5NoReply=1 listReadable=1 listReadAt=' + iso(t0 + 19000) + ' clientsReadable=1 clientsAbsent=1 noReply=1 ssidBefore=Zain-5G apBefore=AA:BB:CC:00:00:09 list=' + MAC + ',11:22:33:44:55:66';
ok(blockEvidenceProves(Object.assign({}, done2, { evidence: evExt })) === true,
  'behind-extender verified evidence proves');
ok(blockEvidenceProves(Object.assign({}, done2,
  { evidence: 'OptiXstar MAC blacklist verified on modem single MAC-filter list; list now: ' + MAC })) === false,
  'list-only legacy evidence without scope/disconnect does NOT prove');
ok(blockEvidenceProves(Object.assign({}, done2, { evidence: 'done' })) === false,
  'bare success claim does not prove');
ok(blockEvidenceProves(Object.assign({}, done2,
  { evidence: 'BLOCK_VERIFIED mac=11:22:33:44:55:66 scope=not-associated listReadable=1 listReadAt=' + iso(t0 + 19000) + ' clientsReadable=1 clientsAbsent=1 noReply=1 list=11:22:33:44:55:66' })) === false,
  'evidence for another MAC does not prove');

// 7) إلغاء مثبت: MAC غائب من القائمة
const un = { id: 'c3', type: 'unblock_device', status: 'done', archived: false,
  createdAt: iso(t0), executedAt: iso(t0 + 20000),
  payload: { deviceId: 'd1', mac: MAC, prevBlocked: true },
  result: 'أُلغي', evidence: 'UNBLOCK_VERIFIED mac=' + MAC + ' scope=per-ssid-dual macIdentity=single-mac ssid1InList=0 ssid5InList=0 listReadable=1 listReadAt=' + iso(t0 + 19000) + ' list=11:22:33:44:55:66' };
ok(blockEvidenceProves(un) === true, 'unblock evidence proves');
ok(blockEvidenceProves(Object.assign({}, un,
  { evidence: 'UNBLOCK_VERIFIED mac=' + MAC + ' scope=per-ssid-dual macIdentity=single-mac ssid1InList=0 ssid5InList=0 listReadable=1 listReadAt=' + iso(t0 + 19000) + ' list=' + MAC })) === false,
  'unblock with MAC still listed does not prove');
S.devices = [iphone({ blocked: true })]; S.commands = [un];
reconcileBlockStates(t0 + 30000);
ok(S.devices[0].blocked === false, 'proven unblock clears blocked');
ok(deviceBlockState(S.devices[0], S.commands, t0 + 30000).key === 'unblocked',
  'one clear unblocked state');

// 8) واجهة: زر معاكس واضح، لا قلب متفائل، تحذير قبل المؤثر + MAC خاص
const seg = h.slice(h.indexOf('async function toggleBlock'), h.indexOf('async function toggleBlock') + 4200);
ok(seg.includes('confirmAsync'), 'warning before impactful action');
ok(seg.slice(seg.indexOf('const type=prevBlocked')).indexOf('d.blocked=!prevBlocked')<0, 'no optimistic flip before modem proof');
ok(seg.includes('isPrivateMac'), 'private MAC warning in toggle');
ok(seg.includes('ssid:'), 'payload carries SSID scope');
ok(h.includes('إلغاء الحظر') && h.includes('🚫 حظر الجهاز'), 'opposite buttons clear');
ok(h.includes('deviceBlockState(d,S.commands,Date.now())'), 'row uses single state');
ok(h.includes('حالة الحظر:'), 'row shows explicit block state line');

// 9) مساعد 14: نطاق + انقطاع فعلي أو فشل صريح مع تراجع، ونتيجة فورية قبل المسح
ok(bat.includes("home-agent-17"), 'agent 14');
ok(bat.includes('BLOCK_VERIFIED mac='), 'structured block evidence');
ok(bat.includes('UNBLOCK_VERIFIED mac='), 'structured unblock evidence');
ok(bat.includes('scope=per-ssid-dual'), 'scope disconnect evidence');
ok(bat.includes('Test-DeviceStillAssociated'), 'association recheck after filter');
ok(bat.includes('Get-NeighborMacForIp'), 'behind-extender same-MAC reachability check');
ok(/ما زال يعمل الآن/.test(bat), 'explicit scope failure text');
const loop = bat.slice(bat.indexOf('$commands=@(); if($doc.commandsJson)'));
ok(loop.indexOf('immediate results patch') > -1
  && loop.indexOf('immediate results patch') < loop.indexOf('$scanDue='),
  'command results patched before post-block scan (no deadline starvation)');

console.log('block state/scope OK (' + n + ' checks)');
