// اختبار حماية الأسرة 1.18.7 بلا متصفح: DOM وهمي + مخزن Firestore وهمي محقون.
// يغطي: حجز شبكة جديدة ببصمة MAC المودم، منع ربط شبكة مالك آخر مع طلب وتنبيه،
// اعتماد ورفض بتحذير، ترقية البصمة البديلة، ابن ببريد ووضع مقفل يرفض التعديل،
// جهاز MAC جديد pending ثم اعتماد، وجهاز معروف/يدوي approved.
// node tests/family-protection-click-test.js
"use strict";
const fs = require("fs"), path = require("path"), assert = require("assert"), vm = require("vm");
const html = fs.readFileSync(path.join(__dirname, "..", "index.html"), "utf8");
const script = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)][1][1];

function makeEl(id) {
  return { id, innerHTML: "", textContent: "", value: "", checked: false, disabled: false,
    style: {}, dataset: {}, classList: { add(){}, remove(){}, toggle(){} },
    addEventListener(){}, querySelector(){ return makeEl("q"); },
    scrollIntoView(){}, click(){}, remove(){}, appendChild(){}, setAttribute(){} };
}
const els = {};
const storage = {};
const sandbox = {
  console, setTimeout, clearTimeout, setInterval: () => 0, URL, Blob: class {}, TextEncoder, TextDecoder,
  crypto: require("crypto").webcrypto,
  localStorage: { getItem: k => storage[k] ?? null, setItem: (k,v)=>{storage[k]=v;}, removeItem: k=>{delete storage[k];} },
  navigator: { userAgent: "node-test" },
  location: { protocol: "file:", hostname: "localhost", pathname: "/index.html", href: "file:///index.html" },
  document: {
    documentElement: { dataset: {}, style: { setProperty(){}, removeProperty(){} } },
    getElementById: id => els[id] || (els[id] = makeEl(id)),
    querySelector: () => null, querySelectorAll: () => [],
    createElement: () => makeEl("new"), head: makeEl("head"), body: makeEl("body"),
  },
  fetch: async () => { throw new Error("offline-test"); },
  matchMedia: () => ({ matches: false }),
  prompt: () => null,
};
sandbox.window = sandbox; sandbox.globalThis = sandbox;
sandbox.window.addEventListener = () => {};
vm.createContext(sandbox);
vm.runInContext(script, sandbox);

// مخزن Firestore وهمي بنفس واجهة fpStore
function fakeStore() {
  const docs = {};
  return { docs,
    get: async p => docs[p] ? Object.assign({ id: p.split("/").pop() }, JSON.parse(JSON.stringify(docs[p]))) : null,
    set: async (p, data) => { docs[p] = JSON.parse(JSON.stringify(data)); },
    update: async (p, data) => { docs[p] = Object.assign({}, docs[p], JSON.parse(JSON.stringify(data))); },
    query: async (coll, field, val) => Object.entries(docs)
      .filter(([p, d]) => p.startsWith(coll + "/") && d[field] === val)
      .map(([p, d]) => Object.assign({ id: p.split("/").pop() }, JSON.parse(JSON.stringify(d)))),
  };
}
const store = fakeStore();
sandbox.FP_STORE = store;
const S = vm.runInContext("S", sandbox);
const tick = () => new Promise(r => setTimeout(r, 10));
const registryDocs = () => Object.entries(store.docs).filter(([p]) => p.startsWith("networkRegistry/"));
const linkReqs = () => Object.entries(store.docs).filter(([p]) => p.startsWith("networkLinkRequests/"))
  .map(([p, d]) => Object.assign({ id: p.split("/").pop() }, d));

// تأكيد منبثق التحذير: نتحقق من نصه ثم نضغط «نعم، تابع» برمجياً
async function confirmYes(promise, mustInclude) {
  await tick();
  assert(els.modal.innerHTML.includes("نعم، تابع"), "confirm modal shown");
  (mustInclude || []).forEach(x =>
    assert(els.modal.innerHTML.includes(x), "warning missing: " + x));
  sandbox.window._confirmResolve(true);
  return promise;
}
function asUser(uid, email) {
  S.user = { uid, email };
  S.profile = { name: email }; S.role = "tenantAdmin"; S.tenantId = uid;
  S.tenant = { name: "بيت " + email };
  S.sub = { planId: "family", status: "trial",
    endsAt: vm.runInContext("addDays(todayStr(),30)", sandbox) };
  S.childMode = false; S.familyChild = null;
}
const scan1 = { format: "home-net-assistant", ssid: "HomeNet", gatewayIp: "192.168.1.1",
  gatewayMac: "aa-bb-cc-dd-ee-01", scannedAt: new Date().toISOString(),
  devices: [
    { ip: "192.168.1.1", mac: "AA:BB:CC:DD:EE:01", name: "modem", role: "gateway" },
    { ip: "192.168.1.50", mac: "11:22:33:44:55:66", name: "جوال الابن", role: "" },
  ] };

(async () => {
  await tick();
  assert.strictEqual(vm.runInContext("APP_VERSION", sandbox), "1.19.10");

  // 1) حجز شبكة جديدة ببصمة MAC المودم + جهاز جديد pending والمودم معتمد
  asUser("owner1uid000", "dad@example.com");
  S.homes = [{ id: "home1", name: "بيتي", archived: false }];
  S.devices = []; S.members = [];
  let res = await sandbox.mergeScan(JSON.parse(JSON.stringify(scan1)));
  assert(!res.blocked && res.added === 2, "scan merged");
  assert.strictEqual(res.source, "modem-mac");
  assert.strictEqual(registryDocs().length, 1, "one registry record");
  const [regPath, reg] = registryDocs()[0];
  assert(/^networkRegistry\/[0-9a-f]{64}$/.test(regPath), "sha256 fingerprint id");
  assert.strictEqual(reg.ownerUid, "owner1uid000");
  assert.strictEqual(reg.gatewayMac, "AA:BB:CC:DD:EE:01");
  assert.strictEqual(reg.fingerprintSource, "modem-mac");
  assert.strictEqual(reg.status, "active");
  const phone = S.devices.find(d => d.mac === "11:22:33:44:55:66");
  const modem = S.devices.find(d => d.mac === "AA:BB:CC:DD:EE:01");
  assert.strictEqual(phone.approvalStatus, "pending", "new MAC pending");
  assert.strictEqual(modem.approvalStatus, "approved", "gateway device approved");
  assert.strictEqual(S.homes[0].gatewayMac, "AA:BB:CC:DD:EE:01");
  S.tab = "overview"; sandbox.render();
  assert(els.app.innerHTML.includes("أجهزة جديدة بانتظار اعتمادك"), "pending card");
  assert(els.app.innerHTML.includes("بانتظار الاعتماد"), "pending badge");
  console.log("✓ حجز شبكة جديدة ببصمة MAC المودم وجهاز جديد بانتظار الاعتماد");

  // 2) اعتماد الجهاز بتحذير، ثم فحص معروف يبقى approved بلا تكرار
  await confirmYes(sandbox.approveDevice(phone.id), ["اعتماد جهاز", "جوال الابن", "موثوقاً"]);
  assert.strictEqual(phone.approvalStatus, "approved");
  res = await sandbox.mergeScan(JSON.parse(JSON.stringify(scan1)));
  assert(!res.blocked && S.devices.length === 2, "known scan no duplicates");
  assert.strictEqual(S.devices.find(d => d.mac === phone.mac).approvalStatus, "approved",
    "known device stays approved");
  assert.strictEqual(res.pending, 0);
  console.log("✓ اعتماد جهاز بتحذير وجهاز معروف يبقى معتمداً");

  // 3) جهاز يدوي من المالك معتمد ضمنياً، وMAC خاطئ مرفوض برسالة
  els.d_name = Object.assign(makeEl("d_name"), { value: "تلفزيون" });
  els.d_mac = Object.assign(makeEl("d_mac"), { value: "22:33:44:55:66:77" });
  els.d_home = Object.assign(makeEl("d_home"), { value: "home1" });
  els.d_member = Object.assign(makeEl("d_member"), { value: "" });
  sandbox.addDevice();
  assert.strictEqual(S.devices.find(d => d.name === "تلفزيون").approvalStatus, "approved");
  els.d_mac.value = "ليس-mac";
  sandbox.addDevice();
  assert(els.modal.innerHTML.includes("صيغة MAC غير صحيحة"), "bad mac message");
  console.log("✓ جهاز يدوي معتمد ضمنياً وMAC خاطئ مرفوض بمنبثق");

  // 4) حساب آخر يحاول ربط نفس الشبكة: منع كامل + طلب ربط + منبثق، بلا استيراد
  asUser("other2uid000", "other@example.com");
  S.homes = []; S.devices = []; S.members = [];
  res = await sandbox.mergeScan(JSON.parse(JSON.stringify(scan1)));
  assert(res.blocked && res.added === 0, "blocked merge");
  assert.strictEqual(S.devices.length, 0, "nothing imported");
  assert(els.modal.innerHTML.includes("مسجلة بحساب مالك آخر"), "blocked modal");
  assert(els.modal.innerHTML.includes("إلا بموافقته"), "blocked modal consent");
  assert.strictEqual(linkReqs().length, 1, "one link request");
  let req = linkReqs()[0];
  assert.strictEqual(req.status, "pending");
  assert.strictEqual(req.ownerUid, "owner1uid000");
  assert.strictEqual(req.requesterUid, "other2uid000");
  assert.strictEqual(req.requesterEmail, "other@example.com");
  // محاولة ثانية لا تكرر الطلب المعلق
  res = await sandbox.mergeScan(JSON.parse(JSON.stringify(scan1)));
  assert(res.blocked && linkReqs().length === 1, "no duplicate pending request");
  console.log("✓ منع ربط شبكة مالك آخر مع طلب ربط ومنبثق وبلا استيراد");

  // 5) المالك يرى التنبيه مرة واحدة بالجلسة والبطاقة بعدّاد، ويرفض بتحذير
  asUser("owner1uid000", "dad@example.com");
  S.homes = [{ id: "home1", name: "بيتي", archived: false }];
  S.devices = []; S._linkReqNotified = false;
  els.modal.innerHTML = "";
  await sandbox.loadLinkRequests();
  assert.strictEqual(S.linkRequests.length, 1);
  assert(els.modal.innerHTML.includes("طلب ربط شبكتك بانتظار قرارك"), "owner notified once");
  els.modal.innerHTML = "";
  await sandbox.loadLinkRequests();
  assert.strictEqual(els.modal.innerHTML, "", "not notified twice in session");
  S.tab = "overview"; sandbox.render();
  assert(els.app.innerHTML.includes("طلبات ربط شبكتك"), "link requests card");
  assert(els.app.innerHTML.includes("other@example.com"), "requester email shown");
  await confirmYes(sandbox.rejectLinkRequest(req.id), ["رفض طلب ربط", "other@example.com", "وحدك"]);
  assert.strictEqual(linkReqs()[0].status, "rejected");
  assert.strictEqual(registryDocs()[0][1].ownerUid, "owner1uid000", "still mine after reject");
  console.log("✓ تنبيه المالك مرة واحدة وبطاقة بعدّاد ورفض بتحذير");

  // 6) الطالب يعيد المحاولة، والمالك يعتمد بتحذير فتنتقل الملكية ويُربط
  asUser("other2uid000", "other@example.com");
  S.homes = []; S.devices = [];
  res = await sandbox.mergeScan(JSON.parse(JSON.stringify(scan1)));
  assert(res.blocked && linkReqs().length === 2, "new request after reject");
  req = linkReqs().find(r => r.status === "pending");
  asUser("owner1uid000", "dad@example.com");
  S._linkReqNotified = true;
  await sandbox.loadLinkRequests();
  await confirmYes(sandbox.approveLinkRequest(req.id),
    ["اعتماد طلب ربط", "other@example.com", "ستنتقل ملكية سجل شبكتك"]);
  assert.strictEqual(linkReqs().find(r => r.id === req.id).status, "approved");
  assert.strictEqual(registryDocs()[0][1].ownerUid, "other2uid000", "ownership transferred");
  asUser("other2uid000", "other@example.com");
  S.homes = [{ id: "home2", name: "بيتي الجديد", archived: false }]; S.devices = [];
  res = await sandbox.mergeScan(JSON.parse(JSON.stringify(scan1)));
  assert(!res.blocked && res.added === 2, "requester links after approval");
  console.log("✓ اعتماد بتحذير ينقل ملكية الشبكة للطالب فيربطها");

  // 7) بصمة بديلة ssid+بوابة ثم ترقية لبصمة MAC عند توفره
  let fp = await sandbox.claimOrCheckNetwork({ ssid: "ZainHome", gatewayIp: "192.168.8.1" });
  assert(fp.ok && fp.source === "ssid-gateway", "fallback claim");
  const legacy = registryDocs().find(([, d]) => d.ssid === "ZainHome");
  assert.strictEqual(legacy[1].fingerprintSource, "ssid-gateway");
  fp = await sandbox.claimOrCheckNetwork(
    { ssid: "ZainHome", gatewayIp: "192.168.8.1", gatewayMac: "AA:BB:CC:DD:EE:99" });
  assert(fp.ok && fp.source === "modem-mac", "upgraded to modem-mac");
  const legacyAfter = registryDocs().find(([p]) => p === legacy[0]);
  assert.strictEqual(legacyAfter[1].status, "archived", "legacy archived after upgrade");
  assert(registryDocs().some(([, d]) => d.gatewayMac === "AA:BB:CC:DD:EE:99" && d.status === "active"));
  console.log("✓ بصمة بديلة ssid+بوابة تُرقّى لبصمة MAC المودم وتُؤرشف");

  // 8) إضافة منزل يدوياً: MAC شبكة غيري ممنوع، وMAC خاطئ مرفوض، وجديد يُحجز
  asUser("owner1uid000", "dad@example.com");
  S.homes = []; S.devices = []; S.members = [];
  const setHomeForm = (name, ssid, ip, mac) => {
    els.h_name = Object.assign(makeEl("h_name"), { value: name });
    els.h_addr = Object.assign(makeEl("h_addr"), { value: "" });
    els.h_router = Object.assign(makeEl("h_router"), { value: "" });
    els.h_source = Object.assign(makeEl("h_source"), { value: "router" });
    els.h_phone_brand = Object.assign(makeEl("h_phone_brand"), { value: "" });
    els.h_phone_model = Object.assign(makeEl("h_phone_model"), { value: "" });
    els.h_conn = Object.assign(makeEl("h_conn"), { value: "cable" });
    els.h_ssid = Object.assign(makeEl("h_ssid"), { value: ssid });
    els.h_gateway_ip = Object.assign(makeEl("h_gateway_ip"), { value: ip });
    els.h_gateway_mac = Object.assign(makeEl("h_gateway_mac"), { value: mac });
  };
  setHomeForm("بيت غيري", "HomeNet", "192.168.1.1", "AA:BB:CC:DD:EE:01");
  await sandbox.addHome();
  assert.strictEqual(S.homes.length, 0, "manual blocked home not saved");
  assert(els.modal.innerHTML.includes("مسجلة بحساب مالك آخر"), "manual blocked modal");
  setHomeForm("بيتي", "", "", "xyz");
  await sandbox.addHome();
  assert.strictEqual(S.homes.length, 0);
  assert(els.modal.innerHTML.includes("صيغة MAC المودم غير صحيحة"), "manual bad mac");
  setHomeForm("بيتي", "MyHome", "192.168.0.1", "aa:bb:cc:dd:ee:55");
  await sandbox.addHome();
  assert.strictEqual(S.homes.length, 1, "manual home saved");
  assert.strictEqual(S.homes[0].gatewayMac, "AA:BB:CC:DD:EE:55");
  assert.strictEqual(S.homes[0].fingerprintSource, "modem-mac");
  console.log("✓ إضافة يدوية: منع شبكة الغير ورفض MAC خاطئ وحجز MAC جديد");

  // 9) ابن ببريد ينشئ familyMembers بلا صلاحيات، وأرشفته تؤرشف سجله
  S.tab = "members"; sandbox.render();
  assert(els.app.innerHTML.includes("الأبناء بلا أي صلاحية"), "explicit child note");
  assert(els.app.innerHTML.includes("m_email"), "child email field");
  els.m_name = Object.assign(makeEl("m_name"), { value: "ابني" });
  els.m_kind = Object.assign(makeEl("m_kind"), { value: "child" });
  els.m_age = Object.assign(makeEl("m_age"), { value: "12" });
  els.m_filter = Object.assign(makeEl("m_filter"), { value: "kids" });
  els.m_limit = Object.assign(makeEl("m_limit"), { value: "120" });
  els.m_bedstart = Object.assign(makeEl("m_bedstart"), { value: "22:00" });
  els.m_bedend = Object.assign(makeEl("m_bedend"), { value: "06:00" });
  els.m_home = Object.assign(makeEl("m_home"), { value: S.homes[0].id });
  els.m_email = Object.assign(makeEl("m_email"), { value: "Kid@Example.com" });
  await sandbox.addMember();
  const kid = S.members.find(m => m.name === "ابني");
  assert(kid && kid.kind === "child" && kid.email === "kid@example.com", "child saved");
  let fam = store.docs["familyMembers/kid@example.com"];
  assert(fam && fam.ownerUid === "owner1uid000" && fam.memberId === kid.id, "familyMembers created");
  assert.strictEqual(fam.role, "child");
  assert.strictEqual(fam.permissions, "none");
  assert.strictEqual(fam.status, "active");
  await confirmYes(sandbox.archiveItem("members", kid.id), ["أرشفة", "ابني"]);
  assert.strictEqual(store.docs["familyMembers/kid@example.com"].status, "archived",
    "archiving child archives family record");
  await sandbox.restoreItem("members", kid.id);
  assert.strictEqual(store.docs["familyMembers/kid@example.com"].status, "active",
    "restoring child reactivates family record");
  console.log("✓ ابن ببريد ينشئ familyMembers بلا صلاحيات وأرشفته تؤرشف سجله");

  // 10) وضع الابن المقفل: حالة فقط، بلا تبويبات/باقات، والتعديل مرفوض
  const locked = await sandbox.checkChildMode({ uid: "kiduid000000", email: "kid@example.com" });
  assert(locked && S.childMode, "child mode on");
  S.user = { uid: "kiduid000000", email: "kid@example.com" };
  S.role = "child"; S.tenant = null; S.sub = null;
  sandbox.render();
  assert(els.app.innerHTML.includes("حسابك تابع لأسرة"), "child banner");
  assert(els.app.innerHTML.includes("بلا أي صلاحية"), "child no permissions");
  assert(!els.app.innerHTML.includes("إضافة منزل"), "no admin tabs");
  assert(!els.app.innerHTML.includes("إنشاء حساب"), "no plans/subscribe");
  assert.strictEqual(sandbox.guardEdit(), false, "guardEdit refuses child");
  assert(els.modal.innerHTML.includes("لا صلاحية إدارة له إطلاقاً"), "child refusal modal");
  const devCount = S.devices.length;
  sandbox.addDevice();
  assert.strictEqual(S.devices.length, devCount, "child cannot add device");
  res = await sandbox.mergeScan(JSON.parse(JSON.stringify(scan1)));
  assert(res.blocked, "child cannot link network");
  // مالك المنصة لا يُقفل أبداً ولو وُجد سجل ببريده
  assert.strictEqual(await sandbox.checkChildMode(
    { uid: "owneruid0000", email: "halshuhiyb@gmail.com" }), false);
  console.log("✓ وضع الابن المقفل يرفض التعديل والربط والاشتراك");

  console.log("\nكل اختبارات حماية الأسرة ناجحة");
})().catch(e => { console.error("✗", e); process.exit(1); });
