// اختبار 1.19.19: صفحة «شبكتي وأجهزتي» بثلاث خطوات وحالة واحدة،
// وقوائم عمودية مجمّعة من أعلى لأسفل مع «خيارات إضافية» مطوية.
// node tests/simple-portal-nav-test.js
"use strict";
const fs = require("fs"), path = require("path"), assert = require("assert"), vm = require("vm");
const html = fs.readFileSync(path.join(__dirname, "..", "index.html"), "utf8");
assert(html.includes('var APP_VERSION="1.19.20"'), "version 1.19.20");
assert(!html.includes('class="tabs"'), "no horizontal tabs remain");
assert(html.includes(".portal-layout") && html.includes("flex-direction:column"), "vertical nav css");
assert(html.includes("homeAgentSlot"), "green button slot in simple page");
// مساعد المنزل كود صفحة رئيسية لا داخل قالب تقرير PDF
assert(html.indexOf("HOME_AGENT_DAEMON_START") > html.indexOf("w.document.close()"),
  "daemon outside pdf template");
const script = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)][1][1];

function makeEl(id) {
  return { id, innerHTML: "", textContent: "", value: "", checked: false, disabled: false,
    style: {}, dataset: {}, classList: { add(){}, remove(){}, toggle(){} },
    addEventListener(){}, querySelector(){ return makeEl("q"); },
    scrollIntoView(){}, click(){}, remove(){}, appendChild(){}, setAttribute(){} };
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

// ١) غير مربوطة: ثلاث خطوات فقط + حالة واحدة + موضع الزر الأخضر
S.tab = "simple"; sandbox.render();
let app = els.app.innerHTML;
["🏠 شبكتي وأجهزتي", "الحالة: غير مربوطة بعد",
 "اضغط الزر الأخضر أسفل",
 "افتح الملف المنزّل بنقرتين على ويندوز متصل بشبكة البيت",
 "أجهزتك تظهر هنا — اعتمد ما تعرفه", "homeAgentSlot", "تعمل الآن (0)", "ساكنة (0)", "المودم / بوابة الشبكة"]
  .forEach(x => assert(app.includes(x), "simple unlinked missing " + x));
assert.strictEqual((app.match(/<li>/g) || []).length >= 3, true, "three steps");
// القوائم: مجموعات بترتيب منطقي من أعلى لأسفل، والمتقدم مطوي
const order = ["شبكتي", "أسرتي وضيوفي", "متابعة ودعم", "خيارات إضافية"];
const idx = order.map(x => app.indexOf(x));
assert(idx.every((v,i) => v >= 0 && (i === 0 || v > idx[i-1])), "nav groups order " + idx);
assert(app.includes('<details class="nav-group nav-more" >'), "advanced folded closed");
["المنازل والبوابة", "الأجهزة — إدارة متقدمة", "أوامر البوابة", "خدمات إضافية", "إعلاناتي", "نسخة احتياطية"]
  .forEach(x => assert(app.indexOf(x) > app.indexOf("خيارات إضافية"), "advanced inside folded: " + x));
assert(app.includes('class="side-nav"') && app.includes('class="portal-layout"'), "side nav layout");
console.log("✓ مشترك غير مربوط: ٣ خطوات وحالة واحدة وقوائم مجمّعة مطوية المتقدم");

// ٢) جارٍ الربط
S._linking = true; sandbox.render(); app = els.app.innerHTML;
assert(app.includes("الحالة: ⏳ جارٍ الربط"), "linking state");
S._linking = false;
console.log("✓ حالة جارٍ الربط");

// ٣) مربوطة: اعتماد/رفض + حظر + آخر ٥ أحداث مجمعة في الصفحة نفسها
S.homes[0].gatewayStatus = "online"; S.homes[0].discoveryStatus = "done";
S.devices = [
  { id: "d1", name: "جوال حسين", mac: "AA:BB:CC:DD:EE:01", ip: "192.168.1.5",
    approvalStatus: "approved", blocked: false, homeId: "home_main" },
  { id: "d2", name: "جهاز جديد", mac: "AA:BB:CC:DD:EE:02", ip: "192.168.1.6",
    approvalStatus: "pending", blocked: false, homeId: "home_main" },
];
S.commands = [{ id: "c1", type: "block_device", status: "pending", homeId: "home_main",
  label: "حظر جوال حسين", payload: { deviceId: "d1", mac: "AA:BB:CC:DD:EE:01" },
  createdAt: new Date().toISOString(), deadlineAt: Date.now() + 60000 }];
sandbox.render(); app = els.app.innerHTML;
["الحالة: ✅ مربوطة", "بانتظار الاعتماد", "تعمل الآن", "ساكنة", "المودم / بوابة الشبكة", "تحديث الأجهزة الآن", "approveDevice('d2')",
 "rejectDevice('d2')", "toggleBlock('d1')", "حظر الجهاز",
 "سجل الأحداث", "آخر 5 أحداث فقط، مجمعة حسب الجهاز", "طلب الحظر مسجل — لم يُحظر بعد"]
  .forEach(x => assert(app.includes(x), "simple linked missing " + x));
console.log("✓ مربوطة: اعتماد ورفض وحظر وآخر ٥ أحداث مجمعة في الصفحة نفسها");

// ٤) تبويب متقدم: المطوي ينفتح ليُظهر موضعك، والوظائف باقية
S.tab = "devices"; sandbox.render(); app = els.app.innerHTML;
assert(app.includes('<details class="nav-group nav-more" open>'), "advanced opens when active");
assert(app.includes("إضافة جهاز"), "advanced devices page intact");
S.tab = "more"; sandbox.render(); app = els.app.innerHTML;
assert(app.includes("اربط شبكتي تلقائياً"), "assistant still in advanced services");
console.log("✓ الخيارات الإضافية تنفتح عند نشاطها ولا تضيع وظيفة");

// ٥) مالك: مجموعات منصته، وشبكته البسيطة بقائمة واحدة مجمّعة
S.role = "owner"; S.user = { uid: "owner1234567", email: "halshuhiyb@gmail.com" };
S.allTenants = []; S.allSubs = []; S.tab = "overview"; sandbox.render(); app = els.app.innerHTML;
["منصتي", "التواصل والدعم", "إدارة المنصة", "خيارات إضافية", "🏠 شبكتي وأجهزتي"]
  .forEach(x => assert(app.includes(x), "owner nav missing " + x));
S.tab = "myhome"; S.myTab = "simple"; sandbox.render(); app = els.app.innerHTML;
assert(app.includes("🏠 شبكتي وأجهزتي") && app.includes("الحالة: ✅ مربوطة"), "owner simple home");
assert.strictEqual((app.match(/portal-layout/g) || []).length, 1, "one layout, no nested menus");
console.log("✓ مالك: مجموعات واضحة وشبكته البسيطة دون قوائم متداخلة");

console.log("\nكل اختبارات تبسيط البوابة والقوائم ناجحة");
