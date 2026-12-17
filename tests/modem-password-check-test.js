// 1.19.24: فحص كلمة مرور المودم بدخول فعلي قبل الحفظ — الخاطئة لا تُحفظ
// ولا تستبدل المحفوظة، والنافذة تبقى مفتوحة بالنتيجة، والنجاح برسالة ✅،
// وتعذر الوصول/الطراز رسالة مختلفة لا تدعي أن كلمة المرور خاطئة.
const fs=require('fs'),assert=require('assert');
const h=fs.readFileSync(__dirname+'/../index.html','utf8');
const sw=fs.readFileSync(__dirname+'/../sw.js','utf8');
const batBuf=fs.readFileSync(__dirname+'/../assistant/home-agent.bat');
const bat=batBuf.toString('utf8');
assert(h.includes('APP_VERSION="1.19.24"'),'version 1.19.24');
assert(h.includes('assistant/home-agent.bat?v=1.19.24'),'fresh bat download url');
assert(sw.includes('home-net-v1.19.24'),'sw cache bumped');
assert(h.includes('BLOCK_AGENT_MIN_VERSION=17'),'preflight requires verified-password agent');
assert(h.includes('أقدم من home-agent-17'),'outdated message names agent 7');
assert(bat.includes("agentVersion=(FsStr 'home-agent-17')"),'agent version 7');
assert(bat.includes('HomeAgent-v8'),'new mutex so old copy cannot block');
assert(batBuf.toString('binary').split('\n').every((l,i,a)=>i===a.length-1||l.endsWith('\r')),'CRLF preserved');

const prompt=bat.slice(bat.indexOf('function Prompt-ModemCred'),bat.indexOf('function Sha256Hex'));
assert(prompt.includes('جارٍ فحص الدخول إلى المودم الآن'),'busy state while checking');
const iCheck=prompt.indexOf('Test-ModemLogin $cred');
const iSave=prompt.indexOf('Save-ModemCred $cred.user $cred.pass');
assert(iCheck>-1&&iSave>iCheck,'login check before save');
assert(prompt.indexOf('if($check.ok)')<iSave,'save only on verified login');
assert(!prompt.includes("$ok.DialogResult='OK'"),'save button does not close dialog blindly');
assert(prompt.includes('✅ نجح الدخول إلى المودم، كلمة المرور صحيحة وحُفظت مشفرة على هذا الكمبيوتر فقط'),'success message');
assert(prompt.includes("elseif($check.kind -eq 'rejected')"),'rejected branch');
assert(prompt.includes('❌ كلمة مرور المودم غير صحيحة أو اسم المستخدم غير صحيح'),'wrong password message');
assert(prompt.includes('لم تُحفظ الكلمة الخاطئة ولم تتغير المحفوظة الحالية'),'wrong password not saved, previous kept');
const rejected=prompt.slice(prompt.indexOf("elseif($check.kind -eq 'rejected')"));
assert(rejected.includes('$ok.Enabled=$true')&&!rejected.slice(0,rejected.indexOf('}else{')).includes('$f.Close()'),'dialog stays open on rejection');
assert(prompt.includes("$skip.DialogResult='Cancel'"),'skip stays separate, saves nothing');
assert(prompt.includes('UseSystemPasswordChar'),'password eye kept');

for(const fn of ['function Test-ModemLogin','function Test-OptiXstarLogin'])
  assert(bat.includes(fn),fn);
assert(!bat.includes('function Test-HuaweiLogin')&&!bat.includes('function Test-ZteLogin'),
  'no blind Huawei/ZTE login adapters');
const both=bat.slice(bat.indexOf('function Test-ModemLogin'),bat.indexOf('function Get-ModemIdentity'));
assert(both.includes("kind='unreachable'"),'unreachable distinct');
assert(both.includes('لم نجرّب كلمة المرور على المودم'),'unproven model: password never tried');
assert(bat.includes('LG8245X6-10'),'only LG8245X6-10 may save after real login');
console.log('modem password check OK');
