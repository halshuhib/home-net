// اختبار نقر/عرض لتوحيد 1.17.0 بلا متصفح: DOM وهمي بسيط، زائر ثم مشترك ثم مالك.
// node tests/unify-click-test.js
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
};
sandbox.window = sandbox; sandbox.globalThis = sandbox;
sandbox.window.addEventListener = () => {};
vm.createContext(sandbox);
vm.runInContext(script, sandbox);

(async () => {
  await new Promise(r => setTimeout(r, 50));
  // زائر: تسويق + خدمات موحدة + تذييل تواصل/مشاريع
  const app = els.app.innerHTML;
  ["خدمات موحّدة","أدلة المودمات","خدمات الألياف","مساعد الإعداد المحلي","الشروط والخصوصية"]
    .forEach(x => assert(app.includes(x), "visitor missing " + x));
  const footer = els.siteFooter.innerHTML;
  ["+966564982296","halshuhib@gmail.com","halshuhiyb","halshuhiyb2","من خدماتنا","مشاريعنا",
   "حِصن الشبكة","حافلتي الذكية","التقويم السعودي"].forEach(x => assert(footer.includes(x), "footer missing " + x));
  assert(!footer.includes("finance"), "finance-manager must not appear");
  console.log("✓ زائر: خدمات موحدة وتذييل تواصل ومشاريع");

  // نقرات زائر: سياسات، دليل مودم، ألياف، مساعد إعداد
  sandbox.openPolicies();
  assert(els.modal.innerHTML.includes("لا محتوى تصفح"));
  els.mg_brand = Object.assign(makeEl("mg_brand"), { value: "huawei" });
  els.mg_out = makeEl("mg_out"); sandbox.showModemGuide();
  assert(els.mg_out.innerHTML.includes("192.168"));
  els.fb_plan = Object.assign(makeEl("fb_plan"), { value: "300" });
  els.fb_meas = Object.assign(makeEl("fb_meas"), { value: "290" });
  els.fb_out = makeEl("fb_out"); sandbox.fiberCalc();
  assert(els.fb_out.innerHTML.includes("ممتاز"));
  els.sh_q = Object.assign(makeEl("sh_q"), { value: "slow" });
  els.sh_out = makeEl("sh_out"); sandbox.showSetupHelp();
  assert(els.sh_out.innerHTML.includes("قس سرعتك"));
  console.log("✓ نقرات زائر: سياسات ودليل وألياف ومساعد إعداد");

  // مشترك: تبويبات جديدة وخدمات إضافية وجرس
  const S = vm.runInContext("S", sandbox);
  S.user = { uid: "tenant123456", email: "a@example.com" };
  S.profile = { name: "مشترك اختبار" }; S.role = "tenantAdmin"; S.tenantId = "tenant123456";
  S.tenant = { name: "بيت الاختبار" };
  S.sub = { planId: "family", status: "trial", endsAt: vm.runInContext("addDays(todayStr(),3)", sandbox) };
  S.notifications = [{ id: "n1", title: "تنبيه اختبار", body: "نص", status: "unread", createdAt: new Date().toISOString() }];
  S.messages = []; S.tickets = [];
  S.tab = "more"; sandbox.render();
  ["كود إحالتك","خزنة بيانات مودمك","اربط شبكتي تلقائياً","تقرير الأسرة","رقم اشتراكك"]
    .forEach(x => assert(els.app.innerHTML.includes(x), "tenant more missing " + x));
  assert(els.app.innerHTML.includes("ينتهي بعد 3"), "expiry banner");
  assert(els.bellBtn.innerHTML.includes("🔔") && els.bellBtn.innerHTML.includes("1"), "bell badge");
  S.tab = "inbox"; sandbox.render();
  assert(els.app.innerHTML.includes("تنبيه اختبار") && els.app.innerHTML.includes("مراسلة إدارة المنصة"));
  S.tab = "support"; sandbox.render();
  assert(els.app.innerHTML.includes("تذكرة دعم جديدة"));
  console.log("✓ مشترك: خدمات إضافية وجرس وتنبيه انتهاء ودعم وبريد");

  // مالك: توحيد وسياسات وتذاكر
  S.role = "owner"; S.user = { uid: "owner1234567", email: "halshuhiyb@gmail.com" };
  S.allTenants = [{ id: "tenant123456", name: "مشترك", contactEmail: "a@example.com", marketingConsent: true }];
  S.allSubs = []; S.coupons = [{ code: "AHLAN20", pct: 20, planId: "all", active: true, expiresAt: "2027-01-01" }];
  S.tab = "unify"; sandbox.render();
  ["بيانات التواصل والروابط","أكواد الخصم","AHLAN20","الإحالات","وثائق وسياسات"]
    .forEach(x => assert(els.app.innerHTML.includes(x), "owner unify missing " + x));
  S.tab = "support"; sandbox.render();
  assert(els.app.innerHTML.includes("تذاكر دعم المشتركين"));
  console.log("✓ مالك: توحيد وسياسات وأكواد وإحالات وتذاكر");

  // كوبون عند الاشتراك: اختيار ثم تطبيق، وبلا خصم افتراضياً
  sandbox.openSubscribe("family", "yearly");
  ["بلا خصم","su_coupon","su_referral","su_terms"].forEach(x =>
    assert(els.modal.innerHTML.includes(x), "subscribe missing " + x));
  els.su_coupon = Object.assign(makeEl("su_coupon"), { value: "AHLAN20" });
  els.su_plan = Object.assign(makeEl("su_plan"), { value: "family" });
  els.su_coupon_out = makeEl("su_coupon_out");
  sandbox.applyCouponUi();
  assert(S.appliedCoupon && S.appliedCoupon.code === "AHLAN20", "coupon applied");
  assert(els.su_coupon_out.innerHTML.includes("خصم 20%"));
  console.log("✓ اشتراك: كوبون باختيار ثم تطبيق وإحالة وشروط");

  console.log("\nكل اختبارات نقر التوحيد ناجحة");
})().catch(e => { console.error("✗", e); process.exit(1); });
