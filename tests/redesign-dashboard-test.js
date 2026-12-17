// 1.19.25 إعادة تصميم «إدارة شبكة المنزل»: قائمة جانبية يمنى RTL،
// شريط علوي، بطاقات، خريطة Topology، مخطط 24 ساعة، جدول أكثر
// استهلاكاً، رقابة أبوية وتحكم سريع — بقيم حقيقية أو -- وحالة فارغة
// صريحة، دون أي قيمة/اسم من صورة مرجعية ودون زر وهمي.
// node tests/redesign-dashboard-test.js
"use strict";
const fs = require("fs"), path = require("path"), assert = require("assert"), vm = require("vm");
const html = fs.readFileSync(path.join(__dirname, "..", "index.html"), "utf8");
const sw = fs.readFileSync(path.join(__dirname, "..", "sw.js"), "utf8");
let n = 0; const ok = (c, m) => { assert(c, m); n++; };

ok(html.includes('var APP_VERSION="1.19.25"'), "portal 1.19.25");
ok(html.includes("الإصدار 1.19.25</title>"), "title 1.19.25");
ok(sw.includes("home-net-v1.19.25"), "sw cache 1.19.25");
ok(html.includes('<html lang="ar" dir="rtl">'), "RTL document");
ok(html.includes(".portal-layout{display:grid;grid-template-columns:232px"), "right RTL sidebar first column");
ok(html.includes("@media(max-width:640px){.dash-cards{grid-template-columns:minmax(0,1fr)}"), "mobile single-column cards");
ok(html.includes(".dash-table-wrap{overflow-x:auto}"), "mobile table scroll");
ok(html.includes(".switch input:checked+.track"), "switch css");
ok(html.includes("btnPodcast"), "podcast button at top intact");

const script = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)][1][1];
function makeEl(id) {
  return { id, innerHTML: "", textContent: "", value: "", checked: false, disabled: false,
    style: {}, dataset: {}, classList: { add(){}, remove(){}, toggle(){} },
    addEventListener(){}, querySelector(){ return makeEl("q"); },
    scrollIntoView(){}, click(){}, remove(){}, appendChild(){}, setAttribute(){},
    getContext(){ return { fillStyle: "", fillRect(){} }; }, toDataURL(){ return ""; } };
}
const els = {}, storage = {};
const sandbox = {
  console, setTimeout, clearTimeout, setInterval: () => 0, URL, Blob: class {},
  TextEncoder, TextDecoder, crypto: require("crypto").webcrypto,
  localStorage: { getItem: k => storage[k] ?? null,
    setItem: (k,v)=>{storage[k]=v;}, removeItem: k=>{delete storage[k];} },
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
};
sandbox.window = sandbox; sandbox.globalThis = sandbox;
sandbox.window.addEventListener = () => {};
vm.createContext(sandbox);
vm.runInContext(script, sandbox);
const S = vm.runInContext("S", sandbox);
S.user = { uid: "tenant123456", email: "a@example.com" };
S.profile = { name: "مشترك اختبار" }; S.role = "tenantAdmin"; S.tenantId = "tenant123456";
S.tenant = { name: "بيت الاختبار" };
S.sub = { planId: "family", status: "trial",
  endsAt: vm.runInContext("addDays(todayStr(),30)", sandbox) };
S.homes = [{ id: "home_main", name: "منزلي", gatewayStatus: "unknown", discoveryStatus: "not_started" }];
S.devices = []; S.commands = []; S.members = []; S.guestNetworks = []; S.usage = [];
S.notifications = []; S.messages = [];

// ١) حالة فارغة صادقة: كل قيمة -- ولا QR ولا أرقام صورة
S.tab = "dashboard"; sandbox.render();
let app = els.app.innerHTML;
["إدارة شبكة المنزل", "إعادة تشغيل الراوتر", "إضافة جهاز", "اختبار سرعة جديد",
 "الأمان والحماية", "شبكات واي فاي نشطة", "رمز QR — شبكة الضيوف", "الأجهزة النشطة",
 "حالة اتصال الإنترنت", "سرعة الرفع: <strong>--</strong>", "مزود الخدمة: <strong>--</strong>",
 "خريطة الشبكة Topology", "مزود الإنترنت", "الراوتر الرئيسي", "5GHz", "2.4GHz", "LAN سلكي",
 "مخطط الاستهلاك — آخر 24 ساعة", "الاستهلاك الفوري/الساعي: <strong>--</strong>",
 "الأجهزة الأكثر استهلاكاً", "لا أجهزة معروفة بعد",
 "الرقابة الأبوية", "تحكم سريع", "شبكة الضيوف", "تحديد وقت الشاشة",
 "حظر المواقع", "غير مدعوم كزر فوري", "وضع الألعاب", "غير مدعوم بعد", "وضع التركيز",
 "حالة الشبكة:", "التنبيهات", "مشترك اختبار", "ابحث عن جهاز",
 "لا شبكة ضيوف حقيقية بعد، فلا رمز QR وهمياً", "إنشاء شبكة ضيوف",
 "لم تُقرأ أي شبكة واي فاي من مودمك بعد"]
  .forEach(x => ok(app.includes(x), "dashboard empty missing " + x));
ok(!app.includes('class="qrbox"'), "no QR drawn without a real active guest network");
ok(!/Fiber/i.test(app), "no invented Fiber claim");
ok((app.match(/disabled/g) || []).length >= 3, "unsupported switches disabled, no fake toggle");
// القائمة الجانبية كاملة بعدّاد حقيقي صفر
["🏠 الرئيسية", "📱 الأجهزة المتصلة (0)", "🗺️ خريطة الشبكة Topology", "📶 شبكات الواي فاي",
 "🛡️ الأمان والجدار الناري", "👨‍👩‍👧 الرقابة الأبوية", "🛜 شبكة الضيوف",
 "🚀 اختبار السرعة", "⚙️ الإعدادات والراوتر", "🏠 شبكتي وأجهزتي",
 "الأعضاء والأبناء", "الاستهلاك والسرعة", "🎫 الدعم", "خيارات إضافية",
 "المنازل والبوابة", "الأجهزة — إدارة متقدمة", "أوامر البوابة", "خدمات إضافية",
 "إعلاناتي", "نسخة احتياطية"]
  .forEach(x => ok(app.includes(x), "sidebar missing " + x));
console.log("✓ حالة فارغة صادقة وقائمة جانبية كاملة بعدّاد حقيقي");

// ٢) بيانات حقيقية: شبكتان بنطاقين، أجهزة تعمل الآن، ضيوف مفعّلة،
//    قياس سرعة محلي، استهلاك مؤرخ ومسجل، ابن بحدود
const nowIso = new Date().toISOString();
S.homes = [{ id: "home_main", name: "منزلي", gatewayStatus: "online", discoveryStatus: "done",
  modemBrand: "Huawei", modemModel: "LG8245X6-10", modemFirmware: "V500R022C10SPC200",
  modemProvider: "مزود اختبار", gatewayIp: "192.168.1.1", gatewayMac: "AA:BB:CC:DD:EE:99",
  ssidNetworks: [{ name: "Net-5G", band: "5GHz", status: "connected" },
                 { name: "Net-24", band: "2.4GHz", status: "visible" }],
  lastScanAt: nowIso }];
S.devices = [
  { id: "d1", name: "جوال الاختبار", mac: "AA:BB:CC:DD:EE:01", ip: "192.168.1.5",
    currentSsid: "Net-5G", approvalStatus: "approved", memberId: "m1", homeId: "home_main",
    lastSeenAt: nowIso, lastReplyAt: nowIso, sources: ["ping"], seenCount: 3 },
  { id: "d2", name: "تلفاز الاختبار", mac: "AA:BB:CC:DD:EE:02", ip: "192.168.1.6",
    currentSsid: "Net-24", approvalStatus: "approved", memberId: "", homeId: "home_main",
    lastSeenAt: nowIso, lastReplyAt: nowIso, sources: ["ping"], seenCount: 3 },
];
S.members = [{ id: "m1", name: "ابن الاختبار", kind: "child", dailyLimitMin: 120,
  bedStart: "22:00", bedEnd: "06:00", homeId: "home_main", paused: false }];
S.guestNetworks = [{ id: "g1", homeId: "home_main", ssid: "Guests-Test", password: "testpass123",
  enabled: true, expiresAt: new Date(Date.now() + 3600e3).toISOString(), durationHours: 24 }];
S.usage = [
  { id: "u1", deviceId: "d1", memberId: "m1", date: vm.runInContext("todayStr()", sandbox),
    gb: 1.5, minutes: 30, createdAt: nowIso },
  { id: "u2", deviceId: "d2", memberId: "", date: vm.runInContext("todayStr()", sandbox),
    gb: 0.5, minutes: 10, createdAt: nowIso },
];
storage.hn_speed_history = JSON.stringify([{ at: "2026-12-17 20:00", mbps: 87.5, ping: 12 }]);
S.tab = "dashboard"; sandbox.render(); app = els.app.innerHTML;
["📱 الأجهزة المتصلة (2)", "Net-5G", "Net-24", "مزود اختبار", "87.5 Mbps",
 "12 مللي ثانية", "سرعة الرفع: <strong>--</strong>", 'id="qr_g1"', "Guests-Test",
 "جوال الاختبار", "تلفاز الاختبار", "AA:BB:CC:DD:EE:01", "192.168.1.5",
 "-- فوري غير مقاس", "مسجل: 1.50 GB", "أولوية QoS غير مدعومة",
 "ابن الاختبار", "حد يومي: 120 دقيقة", "toggleBlock('d1')", "حظر",
 "من سجلات استهلاك مؤرخة بوقت فعلي"]
  .forEach(x => ok(app.includes(x), "dashboard populated missing " + x));
ok(app.indexOf("جوال الاختبار") < app.indexOf("تلفاز الاختبار"),
  "top consumers ordered by recorded usage");
console.log("✓ بيانات حقيقية: عدّادات وخريطة وQR وجدول وحدود أبناء");

// ٣) كل بند قائمة يفتح قسماً حقيقياً، والتبويبات القديمة باقية
const tabs = { connected: "الأجهزة المتصلة (2 تعمل الآن)", topology: "خريطة الشبكة Topology",
  wifi: "شبكات الواي فاي", security: "الأمان والجدار الناري", parental: "الرقابة الأبوية",
  speed: "اختبار السرعة", settings: "الإعدادات والراوتر", simple: "🏠 شبكتي وأجهزتي",
  members: "الأعضاء", guests: "شبكة ضيوف", usage: "الاستهلاك", support: "الدعم",
  homes: "المنازل", devices: "إضافة جهاز", commands: "الأحداث", more: "خدمات",
  ads: "إعلاناتي", backup: "نسخة", overview: "نظرة" };
Object.keys(tabs).forEach(t => {
  S.tab = t; sandbox.render();
  ok(els.app.innerHTML.includes(tabs[t]), "tab " + t + " renders " + tabs[t]);
});
console.log("✓ كل بنود القائمة والتبويبات القديمة تفتح أقساماً حقيقية");

// ٤) إعادة تشغيل الراوتر: تحذير ثم رسالة عدم دعم، دون أي أمر
(async () => {
  let notes = [];
  sandbox.confirmAsync = async () => true;
  sandbox.notify = m => notes.push(String(m));
  const before = S.commands.length;
  await sandbox.restartRouterUnsupported();
  ok(notes.join(" ").includes("غير مدعومة كأمر من المنصة"), "restart honestly unsupported");
  ok(notes.join(" ").includes("افصل كهرباء المودم 30 ثانية"), "restart manual step");
  ok(S.commands.length === before, "restart queues no invented command");

  // مفتاح الضيوف حقيقي: إيقاف بتأكيد يكتب أمراً، والتشغيل زر معاكس
  await sandbox.dashToggleGuest("g1", false);
  ok(S.guestNetworks[0].enabled === false, "guest switch turns off");
  ok(S.commands.some(c => c.type === "guest_off"), "guest_off command queued");
  await sandbox.dashToggleGuest("g1", true);
  ok(S.guestNetworks[0].enabled === true, "guest switch turns back on");
  ok(S.commands.some(c => c.type === "guest_on"), "guest_on command queued");
  // إلغاء التأكيد لا يغير شيئاً
  sandbox.confirmAsync = async () => false;
  await sandbox.dashToggleGuest("g1", false);
  ok(S.guestNetworks[0].enabled === true, "cancelled guest toggle changes nothing");
  console.log("✓ إعادة تشغيل صادقة ومفتاح ضيوف حقيقي بزر معاكس");

  // ٥) مالك-شبكتي: نفس اللوحة داخل لوحة المالك
  S.role = "owner"; S.user = { uid: "owner1234567", email: "halshuhiyb@gmail.com" };
  S.allTenants = []; S.allSubs = []; S.tab = "myhome"; S.myTab = "dashboard";
  sandbox.render(); app = els.app.innerHTML;
  ok(app.includes("إدارة شبكة المنزل") && app.includes("لوحة مالك المنصة"),
    "owner my-home dashboard");
  ok(app.includes("📱 الأجهزة المتصلة (2)"), "owner sidebar real counter");
  console.log("✓ مالك-شبكتي بنفس اللوحة والقائمة");

  console.log("\nredesign dashboard OK (" + n + " checks)");
  process.exit(0); // مؤقتات مهلة الأوامر المعلقة لا تُبقي الاختبار حياً
})().catch(e => { console.error(e); process.exit(1); });
