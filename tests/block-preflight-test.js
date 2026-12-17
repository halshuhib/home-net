// 1.19.24: فحص مسبق قبل حظر/إلغاء حظر — لا طلب معلق إن كان مساعد المنزل غير متصل أو أقدم من home-agent-9 المثبت حياً (سياسة موحدة)
const fs = require('fs'), assert = require('assert');
const h = fs.readFileSync(__dirname + '/../index.html', 'utf8');
const sw = fs.readFileSync(__dirname + '/../sw.js', 'utf8');
assert(h.includes('APP_VERSION="1.19.25"'));
assert(h.includes('assistant/home-agent.bat?v=1.19.25'));
assert(sw.includes('home-net-v1.19.25'));

// toggleBlock يفحص قبل قلب حالة الجهاز، وqueueCommand حارس ثانٍ
const seg = h.slice(h.indexOf('function toggleBlock'), h.indexOf('function toggleBlock') + 3200);
assert(seg.includes('isPhoneHotspotHome'), 'hotspot manual path kept');
assert(seg.indexOf('blockPreflight(currentHomeAgent()') > -1, 'preflight in toggleBlock');
assert(seg.indexOf('blockPreflight(currentHomeAgent()') > -1 && seg.slice(seg.indexOf('const type=prevBlocked')).indexOf('d.blocked=!prevBlocked') < 0,
  'preflight runs and no optimistic flip before modem proof');
assert(seg.includes('recordRejectedBlock(type'), 'rejection recorded as event');
assert(seg.includes('notify(pf.reason)'), 'friendly Arabic modal on rejection');
const q = h.slice(h.indexOf('function queueCommand'), h.indexOf('function queueCommand') + 1800);
assert(q.includes('blockPreflight(currentHomeAgent()'), 'queueCommand guard');
assert(q.includes('return null'), 'no pending command created on rejection');
assert(h.includes('${esc(resultDisplayText(c)||x[2])}'), 'event log shows clear recorded reason, raw proof translated');

const m = h.match(/\/\*BLOCK_PREFLIGHT_START[\s\S]*?\/\*BLOCK_PREFLIGHT_END\*\//);
assert(m, 'preflight helper block present');
global.window = {};
global.S = { commands: [], devices: [{ id: 'd1', name: 'iPhone', blocked: false }] };
let persisted = [];
global.persist = k => persisted.push(k);
global.uid = p => p + '_test1';
eval(m[0]);

const now = Date.parse('2026-12-16T22:50:00+03:00');
const fresh = (over) => Object.assign({
  agentStatus: 'running', desiredState: 'running', agentVersion: 'home-agent-17',
  lastSeenAt: new Date(now - 10000).toISOString()
}, over || {});

// كمبيوتر مطفأ: لا وكيل أصلاً
let r = blockPreflight(null, now, 'حظر', 'iPhone');
assert.strictEqual(r.ok, false); assert.strictEqual(r.code, 'agent_offline');
assert(r.reason.includes('مساعد المنزل غير متصل الآن'));
assert(r.reason.includes('كمبيوتر البيت مشغّلاً ومتصلاً بشبكة البيت'));
assert(r.reason.includes('لم ننشئ طلباً معلقاً'));
assert(r.reason.includes('بقي الجهاز على حالته السابقة'));

// نبضة قديمة (>60 ثانية) — حالة حسين 22:50 بعد إطفاء الكمبيوتر
r = blockPreflight(fresh({ lastSeenAt: new Date(now - 61000).toISOString() }), now, 'حظر', 'iPhone');
assert.strictEqual(r.ok, false); assert.strictEqual(r.code, 'agent_offline');
// حد 60 ثانية بالضبط ما زال حديثاً
assert.strictEqual(blockPreflight(fresh({ lastSeenAt: new Date(now - 60000).toISOString() }), now, 'حظر', 'iPhone').ok, true);
// متوقف صراحة رغم نبضة حديثة
assert.strictEqual(blockPreflight(fresh({ desiredState: 'stopped' }), now, 'إلغاء حظر', 'iPhone').code, 'agent_offline');
// نبضة Firestore Timestamp
assert.strictEqual(blockPreflight(fresh({ lastSeenAt: { toDate: () => new Date(now - 5000) } }), now, 'حظر', 'iPhone').ok, true);

// نبضة حديثة لكن إصدار أقدم من home-agent-9 (أو بلا إصدار معلن)
r = blockPreflight(fresh({ agentVersion: 'home-agent-4' }), now, 'حظر', 'iPhone');
assert.strictEqual(r.ok, false); assert.strictEqual(r.code, 'agent_old');
assert(r.reason.includes('أقدم من home-agent-17'));
assert.strictEqual(blockPreflight(fresh({ agentVersion: 'home-agent-13' }), now, 'حظر', 'iPhone').code, 'agent_old', 'home-agent-13 list-only proof rejected');
assert.strictEqual(blockPreflight(fresh({ agentVersion: 'home-agent-17' }), now, 'حظر', 'iPhone').ok, true, 'home-agent-17 scope proof accepted');
assert(r.reason.includes('حدّث مساعد المنزل مرة واحدة من الزر الأخضر'));
assert(r.reason.includes('لم ننشئ طلباً معلقاً'));
assert.strictEqual(blockPreflight(fresh({ agentVersion: '' }), now, 'حظر', 'iPhone').code, 'agent_old');

// نبضة حديثة وإصدار حديث: يمر
assert.strictEqual(blockPreflight(fresh(), now, 'حظر', 'iPhone').ok, true);
assert.strictEqual(blockPreflight(fresh({ agentVersion: 'home-agent-17' }), now, 'إلغاء حظر', 'iPhone').ok, true);

// الرفض يُسجل حدثاً فاشلاً بسبب واضح، لا طلباً معلقاً، والجهاز لا يتغير
const cmd = recordRejectedBlock('block_device', 'home1',
  { deviceId: 'd1', name: 'iPhone', prevBlocked: false }, 'حظر iPhone',
  blockPreflight(null, now, 'حظر', 'iPhone').reason);
assert.strictEqual(cmd.status, 'failed');
assert.strictEqual(cmd.deadlineAt, null);
assert(cmd.result.includes('مساعد المنزل غير متصل الآن'));
assert.strictEqual(S.commands.filter(c => c.status === 'pending').length, 0, 'no pending request');
assert.strictEqual(S.devices[0].blocked, false, 'device stays in prior state');
assert(persisted.includes('commands'), 'event persisted');

console.log('block preflight OK');
