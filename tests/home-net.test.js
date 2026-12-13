// اختبارات «شبكتي المنزلية» — Node بلا تبعيات: node tests/home-net.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");

const root = path.join(__dirname, "..");
const html = fs.readFileSync(path.join(root, "index.html"), "utf8");
const rules = fs.readFileSync(path.join(root, "firestore.rules"), "utf8");

// استخراج الدوال النقية من index.html وتقييمها
const pure = html.match(/\/\*PURE-BEGIN[\s\S]*?\*\/([\s\S]*?)\/\*PURE-END\*\//);
assert(pure, "PURE block not found");
const api = new Function(pure[1] + `;return {esc,isHttpsUrl,canAdd,subscriptionActive,guestExpired,
  guestExpiryFromHours,genGuestPassword,wifiQrPayload,inBedtime,memberTimeStatus,archiveEntity,
  restoreEntity,activeOnly,quotaStatus,encryptPayload,decryptPayload,DEFAULT_PLANS,addDays,todayStr};`)();

let passed = 0;
function t(name, fn) { fn(); passed++; console.log("✓", name); }

(async () => {
  // حدود الخطة
  const basic = api.DEFAULT_PLANS.find(p => p.id === "basic");
  t("حدود الخطة: تحت الحد مسموح وعنده مرفوض", () => {
    assert(api.canAdd(basic, "homes", 0).ok);
    assert(!api.canAdd(basic, "homes", basic.maxHomes).ok);
    assert(!api.canAdd(basic, "members", basic.maxMembers).ok);
    assert(!api.canAdd(basic, "devices", basic.maxDevices).ok);
    assert(!api.canAdd(null, "homes", 0).ok);
  });
  t("ثلاث خطط افتراضية بحدود وأسعار", () => {
    assert.strictEqual(api.DEFAULT_PLANS.length, 3);
    api.DEFAULT_PLANS.forEach(p => assert(p.maxHomes > 0 && p.maxMembers > 0 && p.maxDevices > 0 && p.priceYear > 0));
  });
  // انتهاء الضيوف
  t("انتهاء شبكة الضيوف بالمدة والإيقاف", () => {
    const now = Date.now();
    const g = { enabled: true, expiresAt: api.guestExpiryFromHours(2, now) };
    assert(!api.guestExpired(g, now));
    assert(api.guestExpired(g, now + 3 * 3600000));
    assert(api.guestExpired({ enabled: false, expiresAt: g.expiresAt }, now));
    assert(api.guestExpired(null, now));
  });
  t("كلمة ضيوف مولّدة وحمولة QR بصيغة WIFI محلياً", () => {
    const pw = api.genGuestPassword(12);
    assert.strictEqual(pw.length, 12);
    assert.strictEqual(api.wifiQrPayload("My;Net", "p:w"), "WIFI:T:WPA;S:My\\;Net;P:p\\:w;;");
  });
  // حد وقت ونوم
  t("موعد النوم يعبر منتصف الليل", () => {
    assert(api.inBedtime("22:00", "06:00", "23:30"));
    assert(api.inBedtime("22:00", "06:00", "05:00"));
    assert(!api.inBedtime("22:00", "06:00", "12:00"));
    assert(api.inBedtime("13:00", "15:00", "14:00"));
    assert(!api.inBedtime("", "", "14:00"));
  });
  t("حالة العضو: إيقاف فوري وحد يومي ونوم", () => {
    assert(api.memberTimeStatus({ paused: true }, 0, "12:00").blocked);
    assert(api.memberTimeStatus({ dailyLimitMin: 60 }, 60, "12:00").blocked);
    assert(!api.memberTimeStatus({ dailyLimitMin: 60 }, 59, "12:00").blocked);
    assert(api.memberTimeStatus({ bedStart: "22:00", bedEnd: "06:00" }, 0, "23:00").blocked);
    assert(!api.memberTimeStatus({ dailyLimitMin: 0 }, 9999, "12:00").blocked);
  });
  // تنقية XSS وروابط https
  t("تنقية XSS لكل معروض", () => {
    assert.strictEqual(api.esc('<script>alert("x")</script>'),
      "&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;");
    assert.strictEqual(api.esc("a'b&c"), "a&#39;b&amp;c");
    assert.strictEqual(api.esc(null), "");
  });
  t("روابط https فقط", () => {
    assert(api.isHttpsUrl("https://example.com/x"));
    assert(!api.isHttpsUrl("http://example.com"));
    assert(!api.isHttpsUrl("javascript:alert(1)"));
    assert(!api.isHttpsUrl(""));
  });
  // أرشفة دون حذف
  t("أرشفة واستعادة دون حذف", () => {
    const e = { id: "1", name: "منزل" };
    const a = api.archiveEntity(e);
    assert(a.archived && a.archivedAt && !e.archived);
    assert(!api.restoreEntity(a).archived);
    assert.strictEqual(api.activeOnly([e, a]).length, 1);
    assert(!/\.delete\s*\(/.test(html), "index.html must not call delete()");
  });
  // اشتراك وباقة
  t("انتهاء الاشتراك وتنبيه باقة الشريحة", () => {
    assert(api.subscriptionActive({ status: "trial", endsAt: "2099-01-01" }, "2026-01-01"));
    assert(!api.subscriptionActive({ status: "active", endsAt: "2020-01-01" }, "2026-01-01"));
    assert(!api.subscriptionActive({ status: "suspended", endsAt: "2099-01-01" }, "2026-01-01"));
    assert.strictEqual(api.quotaStatus(85, 100, 80).level, "warning");
    assert.strictEqual(api.quotaStatus(101, 100, 80).level, "exceeded");
    assert.strictEqual(api.quotaStatus(10, 100, 80).level, "ok");
    assert.strictEqual(api.addDays("2026-01-01", 14), "2026-01-15");
  });
  // نسخة مشفرة صغيرة تُفك
  const box = await api.encryptPayload({ hello: "شبكتي", n: 42 }, "كلمة-سر-قوية");
  const back = await api.decryptPayload(box, "كلمة-سر-قوية");
  t("نسخة مشفرة AES-GCM/PBKDF2 تُفك، ولا تُقرأ بغير كلمتها", () => {
    assert.strictEqual(box.kind, "home-net-encrypted-backup");
    assert.deepStrictEqual(back, { hello: "شبكتي", n: 42 });
    assert(!JSON.stringify(box).includes("شبكتي"));
  });
  let wrongFailed = false;
  try { await api.decryptPayload(box, "خاطئة"); } catch (e) { wrongFailed = true; }
  t("كلمة مرور خاطئة تفشل في فك النسخة", () => assert(wrongFailed));

  // القواعد نصياً: حذف مرفوض وعزل وقيود المشترك
  t("قواعد Firestore: حذف مرفوض في كل المواضع ورفض ما عدا المسموح", () => {
    const deletes = rules.match(/allow delete: if ([^;]+);/g) || [];
    assert(deletes.length >= 12, "expected delete rule in every match, got " + deletes.length);
    deletes.forEach(d => assert(d.includes("if false"), "delete must be denied: " + d));
    assert(rules.includes("match /{document=**}"));
    assert(/allow read, write: if false;/.test(rules));
  });
  t("قواعد Firestore: عزل المشترك وقيود الخطة والإعلان المدفوع", () => {
    assert(rules.includes("isTenantAdmin(tenantId)"));
    assert(rules.includes("halshuhiyb@gmail.com"));
    // المشترك لا يغيّر حالة اشتراكه: تحديث الاشتراك للمالك فقط
    assert(/match \/subscriptions\/\{subId\}[\s\S]*?allow update: if isOwner\(\);/.test(rules));
    // ولا يفعّل إعلانه الإضافي: active/paid ثابتة في تحديثه
    assert(rules.includes("request.resource.data.active == resource.data.active"));
    assert(rules.includes("request.resource.data.paid == resource.data.paid"));
    // قراءة عامة للنشط فقط من إعلانات البنر
    assert(rules.includes("resource.data.active == true || isOwner()"));
    // روابط https في القواعد
    assert(rules.includes("https://.*"));
  });
  t("الواجهة: بنر أعلن هنا وإعلانات مدفوعة ورفع مضغوط 1200×300/150KB", () => {
    assert(html.includes("أعلن هنا"));
    assert(html.includes("1200×300") && html.includes("150KB"));
    assert(html.includes("paymentStatus") && html.includes("oa_preview"));
    assert(html.includes("REPLACE_ME") && html.includes("FIREBASE_CONFIG"));
    assert(html.includes("firebase-app-compat") && html.includes("firebase-auth-compat") && html.includes("firebase-firestore-compat"));
    assert(html.includes("لا نجمع محتوى تصفح"));
    assert(html.includes("بانتظار التنفيذ"));
    assert((html.match(/👁/g) || []).length >= 2, "eye toggle on password fields");
  });

  console.log("\n" + passed + " اختباراً ناجحاً");
})().catch(e => { console.error("✗", e); process.exit(1); });
