// 1.19.24 / home-agent-17: لا «محظور مثبت» كاذب (سياسة موحدة مع حِصن).
// لقطتا حسين 2026-12-17 22:15: لوحة LG8245X6-10 تظهر آيفونه
// CE:1A:88:D6:B3:52 على SSID5، IP 192.168.1.19، Online منذ ساعة
// و27 دقيقة، وزر Add to Blacklist (غير مدرج)، والبوابة قالت
// «يعمل الآن» + «محظور مثبت بقائمة المودم — وقت الإثبات 10:12:23 م».
// هذا الاختبار يثبت حرفياً أن Online + Add to Blacklist + قائمة غير
// مقروءة لا ينتج «مثبت» أبداً، + مثبت حقيقي/مدرج لكنه يعمل/قائمة
// غير مقروءة/إبطال إثبات قديم وعودته بإعادة قراءة كاملة.
// node tests/block-proof-strict-test.js
const fs = require('fs'), assert = require('assert');
const h = fs.readFileSync(__dirname + '/../index.html', 'utf8');
const sw = fs.readFileSync(__dirname + '/../sw.js', 'utf8');
const bat = fs.readFileSync(__dirname + '/../assistant/home-agent.bat', 'utf8');
let n = 0; const ok = (c, m) => { assert(c, m); n++; };

ok(h.includes('APP_VERSION="1.19.25"'), 'portal 1.19.24');
ok(h.includes('assistant/home-agent.bat?v=1.19.25'), 'fresh bat url');
ok(sw.includes('home-net-v1.19.25'), 'sw cache bumped');
ok(h.includes('BLOCK_AGENT_MIN_VERSION=17'), 'preflight requires home-agent-17');
ok(bat.includes("agentVersion=(FsStr 'home-agent-17')"), 'agent 15 heartbeat');

const m = h.match(/\/\*BLOCK_STATE_START[\s\S]*?\/\*BLOCK_STATE_END\*\//);
ok(m, 'block state block present');
global.window = {}; global.persist = () => {};
let seq = 0; global.uid = p => p + '_s' + (++seq);
const MAC = 'CE:1A:88:D6:B3:52';
global.S = { devices: [], commands: [] };
eval(m[0].replace('const BLOCK_TIMEOUT_MS', 'global.BLOCK_TIMEOUT_MS'));

const tProof = Date.parse('2026-12-17T22:12:23+03:00');
const tShot = Date.parse('2026-12-17T22:15:00+03:00');
const iso = ms => new Date(ms).toISOString();
const strictEv = 'BLOCK_VERIFIED mac=' + MAC + ' scope=per-ssid-dual macIdentity=single-mac ssid1InList=1 ssid5InList=1 ssid1FilterEnabled=1 ssid5FilterEnabled=1 ssid1ClientsAbsent=1 ssid5ClientsAbsent=1 ssid1NoReply=1 ssid5NoReply=1'
  + ' listReadable=1 listReadAt=' + iso(tProof - 5000)
  + ' clientsReadable=1 clientsAbsent=1 noReply=1'
  + ' ssidBefore=SSID5 apBefore=modem list=' + MAC;
const provenCmd = over => Object.assign({
  id: 'cP', type: 'block_device', status: 'done', archived: false,
  createdAt: iso(tProof - 30000), executedAt: iso(tProof),
  payload: { deviceId: 'd1', mac: MAC, name: 'iPhone', prevBlocked: false, ip: '192.168.1.19' },
  result: 'حُظر', evidence: strictEv }, over || {});
const iphone = over => Object.assign({
  id: 'd1', name: 'iPhone', mac: MAC, ip: '192.168.1.19', blocked: true,
  archived: false, approvalStatus: 'approved', ssidInterface: 'SSID5',
  modemStatus: 'Online', connectedDuration: '1h27m',
  presence: 'online', lastSeenAt: iso(tShot), lastReplyAt: iso(tShot),
  lastModemSeenAt: iso(tShot) }, over || {});

// 1) لقطة حسين حرفياً: Online + Add to Blacklist (غير مدرج) + قائمة
//    غير مقروءة في آخر مسح، مع إثبات قديم 22:12:23 => أبداً «مثبت».
let d = iphone({ modemBlacklistState: 'unreadable',
  blockCheckAt: iso(tShot), blockListReadable: false, blockListed: false,
  blockClientsReadable: true, blockClientOnline: true, blockReplied: true });
let st = deviceBlockState(d, [provenCmd()], tShot);
ok(st.key !== 'blocked', 'screenshot never yields blocked: ' + st.key);
ok(st.key === 'failed' && /يعمل|باطل/.test(st.label + st.detail), 'explicit failure, proof invalidated');
ok(/الخطوة التالية/.test(st.detail), 'next step explicit');
S.devices = [d]; S.commands = [provenCmd()];
reconcileBlockStates(tShot);
ok(d.blocked === false, 'blocked flag reverted');
ok(S.commands.length === 1, 'original audit kept, no deletion/closure spam');

// 1b) نفس اللقطة لكن القائمة مقروءة وغير مدرج (Add to Blacklist):
//     حتى بلا حضور حديث لا «مثبت».
d = iphone({ presence: 'idle', modemStatus: '', lastSeenAt: iso(tProof - 3600000),
  lastReplyAt: '', lastModemSeenAt: '', modemBlacklistState: 'not-listed',
  blockCheckAt: iso(tShot), blockListReadable: true, blockListed: false,
  blockClientsReadable: true, blockClientOnline: false, blockReplied: false });
st = deviceBlockState(d, [provenCmd()], tShot);
ok(st.key === 'failed' && /غير مدرج/.test(st.label), 'readable list without MAC = not blocked');

// 2) مثبت حقيقي: قراءة حديثة فيها MAC + غياب عملاء + عدم رد،
//    وإعادة قراءة لاحقة كاملة تؤكده.
d = iphone({ presence: 'idle', modemStatus: 'Offline',
  lastSeenAt: iso(tProof - 60000), lastReplyAt: '', lastModemSeenAt: '',
  modemBlacklistState: 'listed', blockCheckAt: iso(tShot),
  blockListReadable: true, blockListed: true, blockClientsReadable: true,
  blockClientOnline: false, blockReplied: false });
ok(blockEvidenceProves(provenCmd()) === true, 'strict evidence proves');
st = deviceBlockState(d, [provenCmd()], tShot);
ok(st.key === 'blocked' && /مثبت بقائمة المودم/.test(st.label), 'real proven block');
ok(/آخر إعادة قراءة/.test(st.detail), 're-read time shown');

// 3) مدرج لكنه يعمل: فشل تغطية + زر معاكس واضح في الصف.
d = iphone({ modemBlacklistState: 'listed', blockCheckAt: iso(tShot),
  blockListReadable: true, blockListed: true, blockClientsReadable: true,
  blockClientOnline: true, blockReplied: true });
st = deviceBlockState(d, [provenCmd()], tShot);
ok(st.key === 'failed' && st.listedButWorking === true
  && /مدرج في قائمة الحظر لكنه يعمل الآن على SSID5/.test(st.label), 'listed but working = coverage failure');
ok(h.includes("toggleBlock('${esc(d.id)}','unblock')")
  && h.includes('>إلغاء إدراج</button>') && h.includes('🔄 إعادة تحقق'), 'opposite button rendered');
ok(h.includes('async function toggleBlock(id,forceType)'), 'force unblock path');

// 4) قائمة غير مقروءة بعد إثبات، والجهاز غائب: غير مؤكد صريح،
//    ثم عودة «مثبت» وحده عند إعادة قراءة كاملة (قابل للعكس).
d = iphone({ presence: 'idle', modemStatus: '', lastSeenAt: iso(tProof - 60000),
  lastReplyAt: '', lastModemSeenAt: '', modemBlacklistState: 'unreadable',
  blockCheckAt: iso(tShot), blockListReadable: false, blockListed: false,
  blockClientsReadable: false, blockClientOnline: false, blockReplied: false });
st = deviceBlockState(d, [provenCmd()], tShot);
ok(st.key === 'failed' && /تعذرت إعادة قراءة/.test(st.label), 'unreadable list = uncertain, proof invalid');
d.blockCheckAt = iso(tShot + 180000); d.blockListReadable = true;
d.blockListed = true; d.blockClientsReadable = true;
st = deviceBlockState(d, [provenCmd()], tShot + 180000);
ok(st.key === 'blocked', 'full re-read restores proven block');

// 5) أدلة ناقصة لا تثبت أبداً: كتابة فقط / بلا قراءة مؤرخة /
//    بلا غياب عملاء / بلا عدم رد / قراءة قديمة / MAC آخر.
const badEvs = [
  'OptiXstar MAC blacklist verified; list now: ' + MAC,
  'BLOCK_VERIFIED mac=' + MAC + ' scope=not-associated list=' + MAC,
  strictEv.replace(' ssid1ClientsAbsent=1', ''),
  strictEv.replace(' ssid5InList=1', ''),
  strictEv.replace('scope=per-ssid-dual', 'scope=not-associated'),
  strictEv.replace(' ssid5NoReply=1', ''),
  strictEv.replace(' clientsReadable=1', ''),
  strictEv.replace('listReadable=1 ', ''),
  strictEv.replace(iso(tProof - 5000), iso(tProof - 3600000)),
  strictEv.replace(MAC, '11:22:33:44:55:66')];
badEvs.forEach((ev, i) => ok(blockEvidenceProves(provenCmd({ evidence: ev })) === false,
  'incomplete evidence #' + i + ' does not prove'));

// 6) مساعد 15: لا قائمة مختلقة، شروط مجتمعة، SSID5 صريح، إعادة
//    قراءة القائمة في المسح، Offline لا حضور.
ok(!bat.includes('if($block){ return $fallbackMac }'), 'no fabricated list from target MAC');
ok(bat.includes('Never fabricate a list'), 'fabrication ban documented in code');
ok(bat.includes('listReadable=') && bat.includes('clientsAbsent=1 noReply=1'),
  'strict evidence tokens emitted');
ok(bat.includes('$legChecked=[bool]($listReadable -and $inList -and $enabled'),
  'all three legs required together');
ok(bat.includes('Wi-Fi Filtering per SSID'), 'per-SSID filtering explicit');
ok(bat.includes("ssidInterface=$ssidInterface") && bat.includes("modemBlacklistState"),
  'SSID1/SSID5 interface + blacklist state in scan');
ok(bat.includes('modemBlacklist=$ssidInfo.blacklist'), 'scan carries blacklist re-read');
ok(bat.includes("($st.perSsid['SSID1'].macs -contains $k) -and ($st.perSsid['SSID5'].macs -contains $k)"),
  'listed only when both SSID lists contain the MAC');
ok(h.includes('اسم الشبكة غير مقروء من إعدادات المودم بعد'),
  'SSID5 shown as-is with reason, no guessed name');
ok(h.includes('blockListReadable') && h.includes('تعذر إعادة القراءة'),
  'portal invalidates on unreadable re-read');

console.log('block proof strict OK (' + n + ' checks)');
