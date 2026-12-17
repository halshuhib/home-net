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
  restoreEntity,activeOnly,quotaStatus,encryptPayload,decryptPayload,DEFAULT_PLANS,addDays,todayStr,
  checkRouterCompatibility,passwordStrength,genStrongWifiPassword,quotaCalculator,buildTenantTips,
  sanitizeRouterRequest,aggregateRouterRequests,DEFAULT_SUPPORTED_ROUTERS,highestPlan,isOwnerEmailAddress,gatewayDiscoveryPlan,autoCompatFromGateway,addMonths,planPricing,billingPeriodLabel,subscriptionPeriodEnd,subscriptionPriceForPeriod,supportedDevicesRows,supportedDeviceWorks,chartBars,revenueByMonth,normalizePhone,validPhone,subscriptionStatusLabel,correctedSubscriptionEnd,CONTACT_TEMPLATES,fillContactTemplate,contactRows,mailtoLink,whatsappLink,qrMatrix,guestActivationStatus,promotionLive,promotionApplies,bestPromotion,activePromotions,promoPricing,promotionSummary,promotionBenefitMonths,APP_VERSION,compareVersions,isPhoneHotspotHome,connectionSourceLabel,hotspotCompatibility,hotspotManualSteps,hotspotAlerts,meterReadingsUsage,MODEM_GATEWAY_CANDIDATES,modemProbePlan,modemProbeVerdict,MODEM_CONSENT_SCOPES,modemConsentStatus,applyDiscoveredRouter,DEFAULT_APPEARANCE,APPEARANCE_PRESETS,APPEARANCE_FONTS,APPEARANCE_IMAGE_SECTIONS,normalizeAppearance,appearanceCssVars,appearanceFontUrl,validAppearanceImage,applyAppearancePreset,validateAdInput,friendlySaveError,normalizeHttpsUrl,adIsLive,carouselAds,clampBannerSpeed,adStateLabel,validateBannerSpeed,firestoreSafeData,validateSettingsInput,validatePlanInput,autoFixAd,autoFixSettings,autoFixPlan,DEFAULT_SETTINGS,dominantColorsFromPixels,themeColorsFromPalette,contrastRatio,normalizeOccasionThemes,occasionThemeActive,resolveOccasionAppearance,OCCASION_PRESETS,detectInstallPlatform,INSTALL_GUIDES,subscriptionInvoice,speedVerdict,networkHealthScore,quotaForecast,planAllows,PLAN_SERVICES,prayerTimes,nextPrayerInfo,DEFAULT_CONTACT,CONTACT_SERVICES,normalizeContact,validateContactInput,couponExpiryFromDays,validateCouponInput,couponLive,applyCoupon,visibleCoupons,referralCodeFor,referralEligible,REFERRAL_DAYS,REFERRAL_MAX,subscriptionNoFor,daysLeft,fiberVerdict,UNIFY_POLICIES,MODEM_GUIDES,SETUP_HELP};`)();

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
    assert.strictEqual(api.DEFAULT_PLANS.length, 4);
    api.DEFAULT_PLANS.forEach(p => assert(p.maxHomes > 0 && p.maxMembers > 0 && p.maxDevices > 0 && p.priceMonth >= 0 && p.annualDiscountPct >= 0 && !('priceYear' in p)));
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
    assert(rules.includes("(?i)https://"));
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


  // اختبار توافق الراوتر
  t("توافق الراوتر: H155-381 مدعوم كلياً وهواوي آخر جزئياً وغريب غير مدعوم", () => {
    assert.strictEqual(api.checkRouterCompatibility({brand:"هواوي",model:"H155-381"}).level,"full");
    assert.strictEqual(api.checkRouterCompatibility({brand:"Brovi",model:"h155 381"}).level,"full");
    assert.strictEqual(api.checkRouterCompatibility({brand:"Huawei",model:"B535-232"}).level,"partial");
    const ox=api.checkRouterCompatibility({brand:"Huawei",model:"LG8245X6-10"});
    assert.strictEqual(ox.level,"partial"); assert(ox.note.includes("OptiXstar")&&ox.note.includes("فحص دخول فعلي")&&ox.note.includes("لا يُعلن إلا بعد إعادة قراءة"));
    assert.strictEqual(api.checkRouterCompatibility({brand:"هواوي",model:"OptiXstar LG8245X6-10"}).level,"partial");
    assert(api.DEFAULT_SUPPORTED_ROUTERS.some(r=>r.model==="LG8245X6-10"&&r.level==="partial"));
    assert.strictEqual(api.checkRouterCompatibility({brand:"TP-Link",model:"Archer C6"}).level,"unsupported");
    const u=api.checkRouterCompatibility({brand:"Netgear",model:"R7000"});
    assert(u.features.length && u.honestNote.includes("بوابة"));
    assert(api.DEFAULT_SUPPORTED_ROUTERS.some(r=>r.model==="H155-381"&&r.level==="full"));
    // قائمة مالك مخصصة تحل محل الافتراضية
    assert.strictEqual(api.checkRouterCompatibility({brand:"TP-Link",model:"Archer C6"},
      [{brand:"TP-Link",model:"Archer C6",level:"full"}]).level,"full");
  });
  t("قوة كلمة المرور وتوليد كلمة قوية محلياً", () => {
    assert(api.passwordStrength("password123").score<=2);
    assert(api.passwordStrength("Xk9!mQ2#vL8p").score>=5);
    const pw=api.genStrongWifiPassword(16);
    assert.strictEqual(pw.length,16);
    assert(api.passwordStrength(pw).score>=4);
  });
  t("حاسبة باقة الشريحة تقدّر الكفاية", () => {
    const r=api.quotaCalculator({quotaGB:100,persons:4,videoHoursPerDay:2,socialHoursPerDay:3,gamingHoursPerDay:1});
    assert(r.dailyGB>0 && r.monthlyGB>r.dailyGB && r.days<30);
    assert(api.quotaCalculator({quotaGB:1000,persons:1,videoHoursPerDay:1}).days>=30);
    assert(api.quotaCalculator({}).verdict.includes("باقتك"));
  });
  t("نصائح المشترك من بياناته: غريب وضيوف وباقة وحد ابن", () => {
    const now=Date.now();
    const tips=api.buildTenantTips({nowMs:now,
      devices:[{id:"d1",name:"جهاز مجهول",memberId:"",archived:false}],
      members:[{id:"m1",name:"ابني",dailyLimitMin:60,archived:false}],
      memberUsage:[{memberId:"m1",minutes:75}],
      guestNetworks:[{id:"g1",enabled:true,expiresAt:new Date(now+3600000).toISOString(),
        enabledAt:new Date(now-72*3600000).toISOString(),
        passwordChangedAt:new Date(now-40*86400000).toISOString(),archived:false}],
      homes:[{id:"h1",gatewayStatus:"online",archived:false}],commands:[],
      usedMonthGB:90,simQuotaGB:100,quotaAlertPct:80});
    const titles=tips.map(x=>x.title).join(" | ");
    assert(titles.includes("غريب")&&titles.includes("قديمة")&&titles.includes("مفتوحة")
      &&titles.includes("النفاد")&&titles.includes("حدّه اليومي"));
    tips.forEach(x=>assert(x.tab&&x.text));
    const ok=api.buildTenantTips({devices:[],members:[],guestNetworks:[],
      homes:[{id:"h1",gatewayStatus:"online"}],commands:[]});
    assert.strictEqual(ok.length,1);assert.strictEqual(ok[0].level,"ok");
  });
  t("سجل الراوترات: تنقية بيانات تقنية فقط وتجميع بالأكثر تكراراً", () => {
    const s=api.sanitizeRouterRequest({brand:"TP-Link",model:"Archer C6",firmware:"1.0",
      city:"الأحساء",interfaces:["تطبيق الشركة"],consent:true,
      password:"سرية",email:"a@b.c",content:"x"});
    assert.deepStrictEqual(Object.keys(s).sort(),
      ["archived","brand","city","consent","firmware","interfaces","model"]);
    assert(!JSON.stringify(s).includes("سرية"));
    const agg=api.aggregateRouterRequests([
      {brand:"TP-Link",model:"Archer C6",city:"الأحساء",interfaces:["تطبيق"],archived:false},
      {brand:"tplink",model:"archer c6",city:"الدمام",interfaces:[],archived:false},
      {brand:"ZTE",model:"MC801A",archived:false},
      {brand:"ZTE",model:"MC801A",archived:true}]);
    assert.strictEqual(agg[0].count,2);assert.strictEqual(agg[1].count,1);
  });
  t("قواعد سجل الراوترات: موافقة وحقول بيضاء وقراءة مالك أو صاحب الطلب فقط", () => {
    assert(rules.includes("match /routerRequests/{reqId}"));
    assert(rules.includes("request.resource.data.consent == true"));
    assert(rules.includes("keys().hasOnly"));
    const rr=rules.slice(rules.indexOf("match /routerRequests/{reqId}"));
    assert(rr.includes("allow read: if isOwner()")&&rr.includes("resource.data.get('uid', '') == request.auth.uid"));
    assert(rr.includes("modemSupportCreateOk")&&rr.includes("allow delete: if false"));
  });
  t("الواجهة: خدمات مجانية للزوار ونصائح وراوترات مطلوبة", () => {
    ["اختبار توافق راوترك","فحص قوة كلمة مرور","حاسبة باقة الشريحة","دليل شبكة ضيوف آمنة",
     "نصائح أمان منزلية","نصائح شبكتك","راوترات مطلوبة","أقرّ وأوافق على إرسال بيانات جهازي التقنية فقط"].forEach(s=>assert(html.includes(s),s));
  });

  t("أدوات الزوار لا تُملأ تلقائياً ببريد أو كلمة مرور الدخول", () => {
    ["hn-router-brand-check","hn-router-model-check","hn-router-firmware-check",
     "hn-wifi-strength-check","autocomplete=\"off\"","data-lpignore=\"true\""].forEach(x=>assert(html.includes(x),x));
    assert(/id="ft_pw"[^>]*|pwField\("ft_pw"[\s\S]{0,220}autocomplete:"new-password"/.test(html));
    assert(html.includes("الفحص محلي في متصفحك فقط"));
    assert(html.includes("ليست حقول دخول"));
    // حقول التوافق الثلاثة بلا type=email/password ولا autocomplete قياسي
    const compat=html.slice(html.indexOf('id="cp_brand"')-80,html.indexOf('id="cp_result"'));
    assert(!/type="(email|password)"/.test(compat));
    assert(!/autocomplete="(email|current-password|username)"/.test(compat));
  });
  t("اشتراك مالك النظام المجاني بأعلى خطة وتوجيه بريده من نموذج الزوار", () => {
    assert.strictEqual(api.highestPlan(api.DEFAULT_PLANS).id,"smallbiz");
    assert.strictEqual(api.highestPlan([{id:"a",priceMonth:10},{id:"b",priceMonth:99,archived:true},{id:"c",priceMonth:50}]).id,"c");
    assert(api.isOwnerEmailAddress(" Halshuhiyb@Gmail.com ","halshuhiyb@gmail.com"));
    assert(!api.isOwnerEmailAddress("other@example.com","halshuhiyb@gmail.com"));
    ["اشتراكي المجاني","createOwnerFreeSubscription","ownerFree:true","دون سداد",
     "هذا بريد مالك النظام ومسجل أصلاً كمالك","إدارة شبكتي"].forEach(x=>assert(html.includes(x),x));
  });
  t("نتيجة التوافق مباشرة وإقرار صريح قبل إرسال بيانات الجهاز فقط", () => {
    ["النتيجة مباشرة","إقرار الخصوصية قبل أي إرسال","لم يُرسل أي شيء ولم يُحفظ",
     "بيانات الجهاز التقنية فقط","أقرّ وأوافق على إرسال بيانات جهازي التقنية فقط",
     "إرسال بإقراري","تأكيد الإقرار: سيُرسل الآن"].forEach(x=>assert(html.includes(x),x));
    // الإرسال محروس بتأشير الإقرار وتأكيد ملخص الحقول
    const submit=html.slice(html.indexOf("async function submitRouterRequest"));
    assert(submit.indexOf("rr_consent")<submit.indexOf('collection("routerRequests")'));
    assert(submit.indexOf("تأكيد الإقرار")<submit.indexOf('collection("routerRequests")'));
  });
  t("اكتشاف تلقائي عبر البوابة واي فاي أو كيبل بحدود متصفح صريحة", () => {
    const cable=api.gatewayDiscoveryPlan("cable"),wifi=api.gatewayDiscoveryPlan("wifi");
    assert(cable.label.includes("كيبل")&&cable.steps.join(" ").includes("LAN"));
    assert(wifi.label.includes("واي فاي")&&wifi.steps.join(" ").includes("الواي فاي"));
    [cable,wifi].forEach(x=>{
      assert(x.steps.join(" ").includes("تتعرف البوابة تلقائياً"));
      assert(x.honestNote.includes("لا تستطيع وحدها اكتشاف الراوتر"));
      assert(x.honestNote.includes("بانتظار التنفيذ"));
    });
    ["startGatewayDiscovery","discover_router","gatewayConnectionType","حفظ الربط وبدء الاكتشاف عبر البوابة"]
      .forEach(x=>assert(html.includes(x),x));
  });

  t("فحص تلقائي بلا إدخال يدوي من بيانات بوابة مكتشفة وإقرار قبل الإرسال", () => {
    const ready=api.autoCompatFromGateway({gatewayStatus:"online",
      discoveredRouter:{brand:"Huawei",model:"H155-381",firmware:"1.0",interfaces:["LAN"]}});
    assert(ready.ready&&ready.result.level==="full"&&ready.device.model==="H155-381");
    const waiting=api.autoCompatFromGateway({gatewayStatus:"unknown"});
    assert(!waiting.ready&&waiting.status.includes("واي فاي أو كيبل"));
    ["لا حاجة لإدخال شركة راوترك أو طرازه يدوياً","اتصل براوتري وافحص تلقائياً",
     "إدخال يدوي احتياطي فقط","صفحة الويب وحدها لا تستطيع اكتشاف راوتر شبكتك المحلية",
     "أقرّ وأوافق على أن ترسل البوابة","بيانات جهازي التقنية فقط",
     "دون إقراري لا تُرسل بيانات جهازي","initAutoCompatCheck","autoCompatFromGateway"]
      .forEach(x=>assert(html.includes(x),x));
    const start=html.slice(html.indexOf("function startAutoCompatCheck"));
    assert(start.indexOf("cp_auto_consent")<start.indexOf("autoCompatStatusHtml()"));
    // الإدخال اليدوي داخل details احتياطي بعد قسم التلقائي
    assert(html.indexOf("اتصل براوتري وافحص تلقائياً")<html.indexOf("إدخال يدوي احتياطي فقط"));
    assert(html.indexOf("إدخال يدوي احتياطي فقط")<html.indexOf('id="cp_brand"'));
  });


  t("خطط شهرية/سنوية بخصم سنوي خاص نسبة ومبلغ توفير", () => {
    const fam=api.DEFAULT_PLANS.find(p=>p.id==="family");
    const pr=api.planPricing(fam,{annualDiscountPct:31});
    assert.strictEqual(pr.monthly,24);assert.strictEqual(pr.yearly,199);
    assert.strictEqual(pr.twelveMonths,288);assert.strictEqual(pr.saving,89);
    assert.strictEqual(pr.discountPct,31);
    assert.strictEqual(api.subscriptionPriceForPeriod(fam,"monthly"),24);
    assert.strictEqual(api.subscriptionPriceForPeriod(fam,"yearly"),199);
    // خطة قديمة بسعر سنوي فقط تُشتق شهريتها دون كسر سعرها السنوي
    const legacy=api.planPricing({priceYear:99},{annualDiscountPct:31});
    assert.strictEqual(legacy.yearly,99);assert(legacy.monthly>=11&&legacy.saving>0&&legacy.discountPct>0);
    // تواريخ انتهاء الفترة: شهر تقويمي وسنة تقويمية مع ضبط نهاية الشهر
    assert.strictEqual(api.subscriptionPeriodEnd("monthly","2026-01-31"),"2026-02-28");
    assert.strictEqual(api.subscriptionPeriodEnd("yearly","2026-12-13"),"2027-12-13");
    assert.strictEqual(api.addMonths("2024-02-29",12),"2025-02-28");
    assert.strictEqual(api.billingPeriodLabel("monthly"),"شهري");
    ["مبدّل فترة الاشتراك","خصم سنوي خاص","وفّر","setBillingPeriod","billingPeriod",
     "الاشتراك الشهري ر.س","خصم سنوي خاص افتراضي","تفعيل بالفترة المختارة","setOwnerBillingPeriod"]
      .forEach(x=>assert(html.includes(x),x));
    // التجربة 14 يوماً باقية وفترة المشترك والمالك محفوظة
    assert(html.includes("TRIAL_DAYS = 14"));
    assert(html.includes("billingPeriod:period"));
  });

  t("قائمة منبثقة بالأجهزة المدعومة جدول مودم وموديل مع بحث", () => {
    const rows=api.supportedDevicesRows(api.DEFAULT_SUPPORTED_ROUTERS,"");
    assert(rows.length>=5);
    const h=rows.find(r=>r.model==="H155-381"&&r.brandAr==="هواوي");
    assert(h&&h.level==="full"&&h.levelLabel==="مدعوم كلياً"&&h.modemName.includes("هواوي"));
    assert(h.works.includes("إدارة كاملة"));
    assert.strictEqual(api.supportedDevicesRows(api.DEFAULT_SUPPORTED_ROUTERS,"H155-381").length,2);
    assert(api.supportedDevicesRows(api.DEFAULT_SUPPORTED_ROUTERS,"هواوي").length>=3);
    assert.strictEqual(api.supportedDevicesRows(api.DEFAULT_SUPPORTED_ROUTERS,"لا يوجد هذا").length,0);
    // قائمة مالك مخصصة تظهر في الجدول
    const custom=api.supportedDevicesRows([{brand:"ZTE",brandAr:"زد تي إي",model:"MC801A",level:"full",note:"مختبر"}], "MC801A");
    assert.strictEqual(custom.length,1);assert(custom[0].modemName.includes("زد تي إي"));
    ["openSupportedDevices","الأجهزة المدعومة","اسم المودم / الشركة","الموديل","مستوى الدعم",
     "ما الذي يعمل","sd_search","supportedDevicesTableHtml(this.value)","modal wide"]
      .forEach(x=>assert(html.includes(x),x));
  });

  t("مؤشرات رسومية محلية بأرقام دقيقة وحالة فارغة صريحة", () => {
    const bars=api.chartBars([{label:"أجهزة",value:10},{label:"<script>",value:5,suffix:"GB"}],"فارغ");
    assert(bars.includes("width:100%")&&bars.includes("width:50%"));
    assert(bars.includes("10")&&bars.includes("5 GB"));
    assert(!bars.includes("<script>")&&bars.includes("&lt;script&gt;")); // XSS منقّاة
    assert(api.chartBars([],"لا بيانات بعد").includes("لا بيانات بعد"));
    assert(api.chartBars([{label:"صفر",value:0}],"حالة فارغة").includes("حالة فارغة"));
    const rev=api.revenueByMonth([
      {paymentLog:[{amount:199,at:"2026-12-01T00:00:00Z"},{amount:24,at:"2026-11-02T00:00:00Z"}]},
      {ownerFree:true,paymentLog:[{amount:0,at:"2026-12-01T00:00:00Z"}]},
      {paymentLog:[{amount:99,at:"2026-12-05T00:00:00Z"}]}
    ],6,"2026-12-13");
    assert.strictEqual(rev.length,6);
    assert.strictEqual(rev[5].value,298);assert.strictEqual(rev[4].value,24);
    ["tenantChartsHtml","ownerChartsHtml","مؤشر الاستهلاك — آخر 7 أيام","مؤشر الأجهزة",
     "مؤشر الأعضاء والأبناء","مؤشر شبكة الضيوف","مؤشر المشتركين السارين حسب الخطة",
     "مؤشر الإيرادات المسجلة","مؤشر الراوترات المطلوبة الأكثر تكراراً",
     "لا استهلاك مسجل في آخر 7 أيام بعد","لا سداد مسجل في آخر 6 أشهر بعد"]
      .forEach(x=>assert(html.includes(x),x));
    // لا مكتبات رسوم خارجية
    assert(!/chart\.js|echarts|highcharts|d3\.js/i.test(html));
  });

  t("بيانات تواصل المشترك: جوال سعودي ودولي وموافقة تسويقية", () => {
    assert.strictEqual(api.normalizePhone("0501234567"),"+966501234567");
    assert.strictEqual(api.normalizePhone("00966501234567"),"+966501234567");
    assert.strictEqual(api.normalizePhone("+44 7700 900123"),"+447700900123");
    assert(api.validPhone("0501234567"));assert(!api.validPhone("123"));assert(!api.validPhone(""));
    ["su_phone","su_city","su_marketing","رقم الجوال (إلزامي","أوافق على تلقي رسائل الإعلانات",
     "myContactCardHtml","saveMyContact","إلغاء التأشير يوقفها","ownerEditContact","ownerSaveContact"]
      .forEach(x=>assert(html.includes(x),x));
  });
  t("مركز التواصل: تصفية وبحث واستبعاد غير الموافقين من الترويج", () => {
    const tenants=[
      {id:"a",name:"أحمد",contactEmail:"a@x.sa",contactPhone:"0501111111",city:"الأحساء",marketingConsent:true},
      {id:"b",name:"سارة",contactEmail:"b@x.sa",contactPhone:"0502222222",city:"الدمام",marketingConsent:false},
      {id:"c",name:"خالد",contactEmail:"c@x.sa",contactPhone:"0503333333",marketingConsent:true}];
    const subs=[{tenantId:"a",planId:"family",status:"active",endsAt:"2027-01-01",billingPeriod:"yearly"},
      {tenantId:"b",planId:"basic",status:"active",endsAt:"2026-01-01",billingPeriod:"monthly"},
      {tenantId:"c",planId:"basic",status:"suspended",endsAt:"2027-01-01"}];
    assert.strictEqual(api.contactRows(tenants,subs,api.DEFAULT_PLANS,"active","",false,"2026-12-13").length,1);
    assert.strictEqual(api.contactRows(tenants,subs,api.DEFAULT_PLANS,"inactive","",false,"2026-12-13").length,2);
    assert.strictEqual(api.contactRows(tenants,subs,api.DEFAULT_PLANS,"all","",true,"2026-12-13").length,2);
    assert.strictEqual(api.contactRows(tenants,subs,api.DEFAULT_PLANS,"all","050222",false,"2026-12-13")[0].tenant.id,"b");
    assert.strictEqual(api.contactRows(tenants,subs,api.DEFAULT_PLANS,"all","الأحساء",false,"2026-12-13").length,1);
    ["ownerContactHtml","مركز التواصل","الفاعلون","غير الفاعلين","قالب الرسالة","واتساب على انفراد",
     "فتح البريد بالمختارين","نسخ أرقام الجوال","نسخ البريدات","آخر تواصل",
     "الإرسال الجماعي المباشر من داخل النظام يحتاج خدمة بريد/واتساب مدفوعة"]
      .forEach(x=>assert(html.includes(x),x));
  });
  t("قوالب تواصل وروابط بريد وواتساب مجانية", () => {
    assert(api.CONTACT_TEMPLATES.renewal && !api.CONTACT_TEMPLATES.renewal.promo);
    assert(api.CONTACT_TEMPLATES.offer.promo && api.CONTACT_TEMPLATES.service.promo);
    const body=api.fillContactTemplate("مرحباً {name} خطتك {plan} حتى {endsAt}",
      {name:"أحمد"},{endsAt:"2027-12-13",startsAt:"2026-12-13",billingPeriod:"yearly"},"العائلية");
    assert(body.includes("أحمد")&&body.includes("العائلية")&&body.includes("2027-12-13"));
    assert(api.mailtoLink(["a@x.sa","b@x.sa"],"عرض","نص").startsWith("mailto:?bcc=a%40x.sa%2Cb%40x.sa"));
    assert.strictEqual(api.whatsappLink("0501234567","مرحباً"),
      "https://wa.me/966501234567?text="+encodeURIComponent("مرحباً"));
  });
  t("حالة عربية وإصلاح انتهاء اشتراك المالك المجاني لسنة واحدة", () => {
    assert.strictEqual(api.subscriptionStatusLabel({status:"active",endsAt:"2027-01-01"},"2026-12-13"),"مفعّل سارٍ");
    assert.strictEqual(api.subscriptionStatusLabel({status:"trial",endsAt:"2026-12-20"},"2026-12-13"),"تجريبي سارٍ");
    assert.strictEqual(api.subscriptionStatusLabel({status:"active",endsAt:"2026-01-01"},"2026-12-13"),"منتهٍ");
    assert.strictEqual(api.subscriptionStatusLabel({status:"suspended",endsAt:"2027-01-01"},"2026-12-13"),"موقوف");
    assert.strictEqual(api.correctedSubscriptionEnd({ownerFree:true,billingPeriod:"yearly",
      startsAt:"2026-12-13",endsAt:"2036-12-10"}),"2027-12-13");
    assert.strictEqual(api.correctedSubscriptionEnd({ownerFree:true,billingPeriod:"monthly",
      startsAt:"2026-12-13",endsAt:"2027-01-13"}),"2027-01-13");
    assert(!html.includes('${esc(sub?sub.status'));
    assert(!html.includes('${esc(S.sub?S.sub.status'));
  });

  t("تسعير: الشهري ونسبة الخصم فقط والسنوي محسوب تلقائياً قبل/بعد", () => {
    // 12 شهرياً وخصم 30% => قبل 144 وبعد 101 وتوفير 43
    const pr=api.planPricing({priceMonth:12,annualDiscountPct:30},{});
    assert.strictEqual(pr.twelveMonths,144);assert.strictEqual(pr.beforeYearly,144);
    assert.strictEqual(pr.yearly,101);assert.strictEqual(pr.saving,43);assert.strictEqual(pr.discountPct,30);
    // تغيير النسبة يخصم السنوي تلقائياً دون أي سعر سنوي مدخل
    assert.strictEqual(api.planPricing({priceMonth:12,annualDiscountPct:50},{}).yearly,72);
    assert.strictEqual(api.planPricing({priceMonth:12,annualDiscountPct:0},{}).yearly,144);
    // الخطط الافتراضية أسعارها السنوية المحسوبة كما كانت معروضة
    const byId=id=>api.planPricing(api.DEFAULT_PLANS.find(x=>x.id===id),{});
    assert.strictEqual(byId("basic").yearly,99);
    assert.strictEqual(byId("family").yearly,199);
    assert.strictEqual(byId("smallbiz").yearly,499);
    // لا حقل إدخال سنوي يدوي في نموذج الخطة؛ المحسوب للقراءة فقط مع معاينة حية
    assert(!html.includes('id="p_price_'));
    ["الاشتراك السنوي (محسوب تلقائياً)","readonly","previewPlanYearly","planCalcText",
     "أدخل الاشتراك الشهري فقط ونسبة الخصم السنوي","السنوي قبل الخصم"]
      .forEach(x=>assert(html.includes(x),x));
  });

  t("عروض مناسبات: سريان ونسبة شهرية/سنوية ومدة استفادة وخطط مشمولة", () => {
    const promo={id:"pr1",name:"عرض اليوم الوطني",occasion:"اليوم الوطني",
      startsAt:"2026-09-20",endsAt:"2026-09-30",monthlyDiscountPct:20,yearlyDiscountPct:40,
      benefitValue:2,benefitUnit:"years",planIds:["family"],active:true,archived:false};
    const fam=api.DEFAULT_PLANS.find(x=>x.id==="family");
    const basic=api.DEFAULT_PLANS.find(x=>x.id==="basic");
    assert(api.promotionLive(promo,"2026-09-23"));
    assert(!api.promotionLive(promo,"2026-10-01"));
    assert(!api.promotionLive(Object.assign({},promo,{active:false}),"2026-09-23"));
    assert(!api.promotionLive(Object.assign({},promo,{archived:true}),"2026-09-23"));
    assert.strictEqual(api.promotionBenefitMonths(promo),24);
    assert.strictEqual(api.promotionBenefitMonths({benefitValue:3,benefitUnit:"months"}),3);
    // سنوي: 199 قبل، خصم 40% => 119 بعد، ولقطة كاملة للحفظ مع الاشتراك
    const pp=api.promoPricing(fam,"yearly",{},[promo],"2026-09-23");
    assert.strictEqual(pp.basePrice,199);assert.strictEqual(pp.price,119);
    assert.strictEqual(pp.discountPct,40);assert.strictEqual(pp.discountAmount,80);
    assert.strictEqual(pp.promotion.name,"عرض اليوم الوطني");
    assert.strictEqual(pp.promotion.priceBefore,199);assert.strictEqual(pp.promotion.priceAfter,119);
    assert.strictEqual(pp.promotion.benefitMonths,24);
    assert.strictEqual(pp.promotion.benefitEndsAt,"2028-09-23");
    // شهري: 24 قبل، خصم 20% => 19 بعد
    const pm=api.promoPricing(fam,"monthly",{},[promo],"2026-09-23");
    assert.strictEqual(pm.price,19);assert.strictEqual(pm.discountPct,20);
    // خطة غير مشمولة وخارج الفترة: لا خصم
    assert.strictEqual(api.promoPricing(basic,"yearly",{},[promo],"2026-09-23").promotion,null);
    assert.strictEqual(api.promoPricing(fam,"yearly",{},[promo],"2026-12-13").price,199);
    // خطط فارغة = كل الخطط، وأفضل عرض هو الأعلى نسبة
    const all=Object.assign({},promo,{id:"pr2",planIds:[],yearlyDiscountPct:10});
    assert(api.promotionApplies(all,"basic","yearly","2026-09-23"));
    assert.strictEqual(api.bestPromotion([all,promo],"family","yearly","2026-09-23").id,"pr1");
    assert.strictEqual(api.activePromotions([promo,all],"2026-09-23").length,2);
    assert(api.promotionSummary(promo).includes("خصم 40% على السنوي"));
    // قالب العرض الترويجي يدرج العرض الساري
    const body=api.fillContactTemplate(api.CONTACT_TEMPLATES.offer.body,{name:"أحمد"},null,"العائلية",promo);
    assert(body.includes("عرض اليوم الوطني")&&body.includes("خصم 40%"));
    ["ownerPromotionsHtml","ownerSavePromotion","ownerTogglePromotion","ownerArchivePromotion",
     "العروض الترويجية بالمناسبات","مدة الاستفادة","الخطط المشمولة","promoBannerHtml","promoPriceHtml",
     "promotion:_pp.promotion","priceBefore:_pp.basePrice","عرض سارٍ الآن"]
      .forEach(x=>assert(html.includes(x),x));
  });

  t("باركود QR صورة محلية حقيقية بصيغة WIFI دون مكتبة خارجية", () => {
    const payload=api.wifiQrPayload("ضيوف-منزلي","TestPass1234");
    const qr=api.qrMatrix(payload);
    assert(qr&&qr.size>=25&&qr.modules.length===qr.size);
    assert(qr.modules.every(r=>r.length===qr.size));
    // عيون التحديد الثلاث في الزوايا
    assert(qr.modules[0][0]&&qr.modules[0][6]&&qr.modules[6][0]);
    assert(qr.modules[3][3]&&qr.modules[3][qr.size-4]&&qr.modules[qr.size-4][3]);
    // تغيير كلمة المرور يغيّر الصورة، والنص الطويل جداً يعيد null بصراحة
    const qr2=api.qrMatrix(api.wifiQrPayload("ضيوف-منزلي","OtherPass987"));
    assert(JSON.stringify(qr.modules)!==JSON.stringify(qr2.modules));
    assert.strictEqual(api.qrMatrix("x".repeat(300)),null);
    assert(api.qrMatrix("x".repeat(140)));
    // لا مكتبة QR خارجية، والرسم على canvas مع تنزيل ومشاركة ونسخ وتحديث عند التعديل
    assert(!/qrcodejs|cdnjs[^"]*qr/i.test(html));
    ["guestQrCanvas","drawGuestQr","downloadGuestQr","shareGuestQr","copyGuestWifiText",
     "تنزيل صورة QR","مشاركة صورة QR","نسخ نص الاتصال","oninput=\"drawGuestQr(",
     "صورة باركود QR للاتصال","image/png"]
      .forEach(x=>assert(html.includes(x),x));
  });

  t("شبكة الضيوف: خطوات تفعيل صادقة وحالة بانتظار البوابة/مفعّلة/موقوفة", () => {
    const now=Date.now();
    const g={id:"g1",homeId:"h1",ssid:"ضيوف",enabled:true,
      expiresAt:new Date(now+3600000).toISOString()};
    const pending=[{type:"guest_on",status:"pending",createdAt:"2026-12-13T07:00:00Z",payload:{guestId:"g1"}}];
    const stP=api.guestActivationStatus(g,pending,{gatewayStatus:"unknown"},now);
    assert.strictEqual(stP.state,"pending");
    assert(stP.label.includes("بانتظار البوابة")&&stP.label.includes("لم تُفعَّل بعد"));
    assert(stP.detail.includes("بانتظار التنفيذ"));
    const done=[{type:"guest_on",status:"done",createdAt:"2026-12-13T07:05:00Z",payload:{guestId:"g1"}}];
    assert.strictEqual(api.guestActivationStatus(g,done,{gatewayStatus:"online"},now).state,"on");
    assert.strictEqual(api.guestActivationStatus(Object.assign({},g,{enabled:false}),done,{},now).state,"off");
    const failed=[{type:"guest_on",status:"failed",createdAt:"2026-12-13T07:06:00Z",payload:{guestId:"g1"}}];
    assert.strictEqual(api.guestActivationStatus(g,failed,{},now).state,"failed");
    ["كيف تُفعَّل شبكة الضيوف؟","البوابة الوسيطة","لم تُفعَّل بعد على الراوتر",
     "فعّلها الآن يدوياً من إعدادات راوترك","Guest Wi-Fi","▶ تشغيل شبكة الضيوف",
     "guestActivationStatus(g,S.commands,h)"]
      .forEach(x=>assert(html.includes(x),x));
  });


  t("نقطة اتصال الجوال: مصدر اتصال وتوافق صريح بلا تحكم فعلي من الويب", () => {
    assert(api.isPhoneHotspotHome({sourceType:"phone_hotspot"}));
    assert(!api.isPhoneHotspotHome({sourceType:"router"}));
    assert(!api.isPhoneHotspotHome({}));
    assert(api.connectionSourceLabel({sourceType:"phone_hotspot",phoneBrand:"هواوي",phoneModel:"P30 lite"}).includes("نقطة اتصال جوال"));
    assert.strictEqual(api.connectionSourceLabel({}),"مودم / راوتر");
    const r=api.checkRouterCompatibility({sourceType:"phone_hotspot",brand:"هواوي",model:"P30 lite"});
    assert.strictEqual(r.level,"hotspot");
    assert(r.label.includes("إدارة")&&r.label.includes("لا تحكم فعلي"));
    assert(r.note.includes("باركود QR")&&r.note.includes("مشاركين"));
    assert(r.honestNote.includes("تطبيقاً على الجوال")&&r.honestNote.includes("لا أمر بوابة"));
    // حتى دون شركة/طراز: نتيجة صريحة لا غير مدعوم
    assert.strictEqual(api.hotspotCompatibility({}).level,"hotspot");
    assert.strictEqual(api.checkRouterCompatibility({brand:"نقطة اتصال",model:""}).level,"hotspot");
    // في جدول الأجهزة المدعومة وقابل للبحث
    const rows=api.supportedDevicesRows(api.DEFAULT_SUPPORTED_ROUTERS,"نقطة اتصال");
    assert.strictEqual(rows.length,1);
    assert.strictEqual(rows[0].level,"hotspot");
    assert(rows[0].works.includes("يدوياً من الجوال"));
    assert(api.supportedDevicesRows(api.DEFAULT_SUPPORTED_ROUTERS,"").some(x=>x.level==="hotspot"));
    ["cp_source","نقطة اتصال جوال (بلا مودم)","h_source","saveHomeSource","phoneBrand","phoneModel"]
      .forEach(x=>assert(html.includes(x),x));
  });

  t("نقطة اتصال الجوال: إعداد ومشاركون وباركود وتنبيهات وخطوات يدوية", () => {
    const now=Date.now();
    const soon={enabled:true,expiresAt:new Date(now+30*60000).toISOString(),
      enabledAt:new Date(now-3600000).toISOString(),passwordChangedAt:new Date(now-40*86400000).toISOString()};
    const alerts=api.hotspotAlerts(soon,now);
    assert(alerts.some(a=>a.title.includes("تنتهي خلال ساعة")));
    assert(alerts.some(a=>a.title.includes("قديمة")));
    const expired=api.hotspotAlerts({enabled:true,expiresAt:new Date(now-1000).toISOString(),
      enabledAt:new Date(now-3*86400000).toISOString()},now);
    assert(expired.some(a=>a.level==="bad"&&a.title.includes("انتهت مدة المشاركة")));
    assert(expired.some(a=>a.title.includes("أكثر من يومين")));
    // خطوات هواوي وأندرويد وآيفون لكل إجراء
    assert(api.hotspotManualSteps("turn_off","هواوي").join(" ").includes("نقطة اتصال Wi-Fi محمولة"));
    assert(api.hotspotManualSteps("turn_on","iPhone").join(" ").includes("Personal Hotspot"));
    assert(api.hotspotManualSteps("block","").join(" ").includes("غيّر كلمة مرور"));
    assert(api.hotspotManualSteps("speed","هواوي").join(" ").includes("مقصود"));
    assert(api.hotspotManualSteps("password","هواوي").join(" ").includes("باركود QR الجديد"));
    ["hotspotGuestHtml","addHotspotParticipant","archiveHotspotParticipant","restoreHotspotParticipant",
     "الأصحاب / المشاركون","مدة المشاركة","حد السرعة المقصود","manualHotspotReminder",
     "لا أمر بوابة بانتظار التنفيذ","مشاركة-جوالي","participants:[]"]
      .forEach(x=>assert(html.includes(x),x));
    // إجراءات الجوال لا تكتب أمر بوابة: فروع hotspot قبل queueCommand في الدوال
    ["toggleGuest","regenGuestPw","saveGuest","toggleBlock","togglePause"].forEach(fn=>{
      const seg=html.slice(html.indexOf("function "+fn),html.indexOf("function "+fn)+900);
      assert(seg.includes("isPhoneHotspotHome"),fn+" hotspot branch");
    });
  });

  t("استهلاك باقة الجوال: قراءات عداد يدوية وحساب وتنبيه نفاد ومؤشر", () => {
    const readings=[
      {id:"1",kind:"hotspot_meter",date:"2026-12-01",meterGB:40,createdAt:"2026-12-01T08:00:00Z"},
      {id:"2",kind:"hotspot_meter",date:"2026-12-05",meterGB:52.5,createdAt:"2026-12-05T08:00:00Z"},
      {id:"3",kind:"hotspot_meter",date:"2026-12-10",meterGB:3,createdAt:"2026-12-10T08:00:00Z"},
      {id:"4",kind:"hotspot_meter",date:"2026-12-11",meterGB:99,archived:true},
      {id:"5",date:"2026-12-11",gb:7}];
    const m=api.meterReadingsUsage(readings);
    assert.strictEqual(m.count,3);
    assert.strictEqual(m.rows[0].deltaGB,0); // خط أساس
    assert.strictEqual(m.rows[1].deltaGB,12.5);
    assert.strictEqual(m.rows[2].deltaGB,3); // دورة جديدة
    assert.strictEqual(m.totalGB,15.5);
    assert.strictEqual(m.latestMeterGB,3);
    assert.strictEqual(api.meterReadingsUsage([]).totalGB,0);
    assert.strictEqual(api.quotaStatus(m.totalGB,18,80).level,"warning");
    ["hotspotUsageHtml","addHotspotMeter","قراءة العداد التراكمية","مؤشر باقة الجوال الرسومي",
     "اقتربت من نفاد الباقة","لا محتوى تصفح"]
      .forEach(x=>assert(html.includes(x),x));
  });

  t("إصدار ظاهر وزر تحديث وفحص نسخة جديدة بنمط التقويم", () => {
    assert.strictEqual(api.APP_VERSION,"1.19.11");
    assert(html.includes("الإصدار 1.19.11")); // في العنوان لاستخراج الفحص
    assert(html.includes('id="appVersion"')&&html.includes('id="btnCheckUpdate"'));
    assert(html.includes("🔄"));
    assert.strictEqual(api.compareVersions("1.8.1","1.8.0"),1);
    assert.strictEqual(api.compareVersions("1.7.0","1.7.0"),0);
    assert.strictEqual(api.compareVersions("1.6.9","1.7.0"),-1);
    assert.strictEqual(api.compareVersions("2.0.0","1.9.9"),1);
    ["forceReload","checkForUpdate","توجد نسخة جديدة","نسختك الحالية","btnApplyUpdate",
     "btnDismissUpdate","updateNotice",'cache:"no-store"',"60*60*1000",
     'url.searchParams.set("v",Date.now().toString())',"serviceWorker"]
      .forEach(x=>assert(html.includes(x),x));
  });


  t("اتصال تلقائي بالمودم: كشف وصول وفتح صفحة دخوله دون جمع بيانات دخوله", () => {
    assert.deepStrictEqual(api.MODEM_GATEWAY_CANDIDATES,
      ["192.168.1.1","192.168.0.1","192.168.8.1","10.0.0.1"]);
    const plan = api.modemProbePlan();
    assert(plan.steps.join(" ").includes("مباشرة") || plan.steps.join(" ").includes("صفحة المودم نفسه"));
    assert(plan.honestNote.includes("المحتوى المختلط") && plan.honestNote.includes("CORS"));
    const ok = api.modemProbeVerdict([{ip:"192.168.1.1",responded:false},
      {ip:"192.168.8.1",responded:true}]);
    assert.deepStrictEqual(ok.responded, ["192.168.8.1"]);
    assert(ok.detail.includes("لا نجمعهما ولا نحفظهما"));
    const none = api.modemProbeVerdict(api.MODEM_GATEWAY_CANDIDATES.map(ip=>({ip,responded:false})));
    assert.strictEqual(none.responded.length, 0);
    assert(none.detail.includes("لا يعني أن مودمك غير موجود"));
    ["probeModemAuto","اتصل بالمودم تلقائياً","صفحة دخول المودم","no-cors",
     "gateway/home_net_gateway.py","البوابة المحلية المجانية","رمز ربط المنزل"]
      .forEach(x=>assert(html.includes(x),x));
    // لا حقل لبيانات دخول المودم في المنصة إطلاقاً
    assert(!html.includes('id="modem_password"') && !html.includes('id="modem_user"'));
  });

  t("تصريح صاحب المودم: نطاق وتاريخ وإلغاء وحفظ مشفر محلي فقط", () => {
    assert.deepStrictEqual(api.MODEM_CONSENT_SCOPES.map(x=>x.id),
      ["discover","devices","guest","block","limits"]);
    const none = api.modemConsentStatus({});
    assert(!none.granted && none.detail.includes("مشفرة محلياً على جهاز البوابة فقط"));
    const granted = api.modemConsentStatus({modemConsent:{granted:true,
      grantedAt:"2026-12-13T08:00:00Z",scope:["discover","guest"]}});
    assert(granted.granted && granted.label.includes("2026-12-13"));
    assert(granted.detail.includes("شبكة الضيوف") && granted.detail.includes("لا في السحابة"));
    const revoked = api.modemConsentStatus({modemConsent:{granted:false,
      revokedAt:"2026-12-14T08:00:00Z",scope:["discover"]}});
    assert(!revoked.granted && revoked.label.includes("ملغى"));
    ["revokeModemConsent","إلغاء تصريح التحكم وحذف بيانات دخول المودم من البوابة",
     "مشفرة محلياً على جهاز البوابة فقط بمفتاح جهازك","لا تُحفظ نصاً صريحاً أبداً",
     "revoke_consent"].forEach(x=>assert(html.includes(x),x));
    const rules = require("fs").readFileSync(
      require("path").join(__dirname,"..","firestore.rules"),"utf8");
    assert(rules.includes("بيانات دخول المودم لا تصل Firestore إطلاقاً"));
    assert(rules.includes("request.resource.data.status in ['done', 'failed']"));
  });

  t("اعتماد المكتشف تلقائياً يملأ الشركة والطراز دون إدخال يدوي", () => {
    const home = {id:"h1",routerModel:"",discoveredRouter:{brand:"Huawei",model:"H155-381"}};
    const out = api.applyDiscoveredRouter(home);
    assert.strictEqual(out.routerModel, "H155-381");
    assert.strictEqual(out.routerBrand, "Huawei");
    assert.strictEqual(home.routerModel, ""); // لا تعديل للأصل
    assert(html.includes("adoptDiscovered"));
    assert(html.includes("اعتماد الشركة والطراز المكتشفين تلقائياً"));
  });


  t("لوحة المظهر: تطبيع ألوان وخطوط وأشكال ونصوص دون XSS", () => {
    const a = api.normalizeAppearance({
      colors:{primary:"#AABBCC",bg:"red;}</style><script>alert(1)</script>"},
      fonts:{heading:"cairo",body:"غير-موجود",baseSize:99,headingWeight:700,lineHeight:9},
      shape:{cardRadius:99,buttonRadius:14,shadow:"strong",density:"compact",headerStyle:"gradient",bannerStyle:"outline",contentWidth:10},
      texts:{mainTitle:"<b>عنواني</b>",slogan:"شعاري"}});
    assert.strictEqual(a.colors.primary, "#aabbcc");
    assert.strictEqual(a.colors.bg, api.DEFAULT_APPEARANCE.colors.bg);
    assert.strictEqual(a.fonts.heading, "cairo");
    assert.strictEqual(a.fonts.body, api.DEFAULT_APPEARANCE.fonts.body);
    assert.strictEqual(a.fonts.baseSize, 20);
    assert.strictEqual(a.fonts.lineHeight, 2.1);
    assert.strictEqual(a.shape.cardRadius, 32);
    assert.strictEqual(a.shape.buttonRadius, 14);
    assert.strictEqual(a.shape.contentWidth, 880);
    assert.strictEqual(a.texts.mainTitle, "عنواني");
    assert.strictEqual(a.texts.slogan, "شعاري");
    assert.deepStrictEqual(api.normalizeAppearance(null), api.DEFAULT_APPEARANCE);
  });

  t("لوحة المظهر: صور الأقسام https أو مرفوعة مضغوطة فقط و12 قسماً", () => {
    assert.strictEqual(api.APPEARANCE_IMAGE_SECTIONS.length, 12);
    assert.deepStrictEqual(api.APPEARANCE_IMAGE_SECTIONS.map(s=>s.key),
      ["logo","hero","members","guests","devices","usage","remote","hotspot","privacy","plans","freeTools","footer"]);
    assert(api.validAppearanceImage("https://example.com/a.jpg"));
    assert(api.validAppearanceImage("data:image/jpeg;base64,/9j/abc="));
    assert(!api.validAppearanceImage("http://example.com/a.jpg"));
    assert(!api.validAppearanceImage("javascript:alert(1)"));
    assert(!api.validAppearanceImage("data:text/html;base64,PHNjcmlwdD4="));
    const a = api.normalizeAppearance({images:{hero:"https://example.com/h.jpg",
      members:"javascript:alert(1)",logo:"data:image/png;base64,iVBORw0KGgo="}});
    assert.strictEqual(a.images.hero, "https://example.com/h.jpg");
    assert.strictEqual(a.images.members, "");
    assert(a.images.logo.startsWith("data:image/png"));
  });

  t("لوحة المظهر: متغيرات CSS وخطوط مجانية وثيمات جاهزة وتبويب مالك بمعاينة حية", () => {
    const vars = api.appearanceCssVars(api.DEFAULT_APPEARANCE);
    assert.strictEqual(vars["--accent"], api.DEFAULT_APPEARANCE.colors.primary);
    assert(vars["--font-heading"].includes("Cairo"));
    assert(vars["--font-body"].includes("IBM Plex Sans Arabic"));
    assert.strictEqual(vars["--btn-radius"], "999px");
    const url = api.appearanceFontUrl(api.DEFAULT_APPEARANCE);
    assert(url.startsWith("https://fonts.googleapis.com/css2?"));
    assert(url.includes("Cairo") && url.includes("IBM+Plex+Sans+Arabic"));
    assert.strictEqual(api.appearanceFontUrl({fonts:{heading:"system",body:"system"}}), "");
    assert(api.APPEARANCE_FONTS.length >= 7);
    assert(api.APPEARANCE_PRESETS.length >= 5);
    const sand = api.applyAppearancePreset(null, "sand");
    assert.strictEqual(sand.colors.primary, "#b7791f");
    assert.strictEqual(sand.fonts.heading, "amiri");
    ["🎨 المظهر والتصميم","ownerDesignHtml","designPreviewChanged","saveDesign",
     "cancelDesign","resetDesign","uploadDesignImage","removeDesignImage",
     "معاينة حية فورية","استعادة المظهر الافتراضي","إزالة تخصيص الصورة",
     "home-net-appearance","platform/settings"].forEach(x=>assert(html.includes(x),x));
    // المظهر في إعدادات المنصة: قراءة عامة وكتابة مالك فقط بالقواعد القائمة
    assert(rules.includes("match /platform/settings"));
    assert(rules.includes("allow read: if true;"));
  });


  t("إعلان المالك: حالة لقطة حسين صحيحة ورابط الوجهة اختياري", () => {
    const v=api.validateAdInput({title:"اعلان دعائي",text:"",linkUrl:"",imageUrl:"",
      imageData:"data:image/jpeg;base64,AAAA",startDate:"2026-12-13",endDate:"2027-01-15",
      price:50,paymentStatus:"paid"},{owner:true});
    assert(v.ok,JSON.stringify(v.errors));
  });
  t("إعلان المالك: كل النواقص دفعة واحدة مع حقولها", () => {
    const v=api.validateAdInput({title:"",text:"",linkUrl:"http://x.example",imageUrl:"ftp://x",
      imageData:"",startDate:"2027-01-15",endDate:"2026-12-13",price:-5,paymentStatus:""},{owner:true});
    assert(!v.ok);
    assert.deepStrictEqual(v.errors.map(e=>e.field),["title","text","link","image","end","price","paid"]);
    v.errors.forEach(e=>assert(e.msg.length>10));
  });
  t("إعلان المشترك: نص إلزامي ورابط اختياري https فقط", () => {
    assert(api.validateAdInput({title:"إعلاني",text:"نص",linkUrl:""},{owner:false}).ok);
    const v=api.validateAdInput({title:"",text:"",linkUrl:"javascript:alert(1)"},{owner:false});
    assert.deepStrictEqual(v.errors.map(e=>e.field),["title","text","link"]);
  });
  t("أسباب فشل الحفظ بالعربية مع المعالجة وإطار منبثق لا فشل صامت", () => {
    assert(api.friendlySaveError({code:"permission-denied"}).includes("الصلاحية"));
    assert(api.friendlySaveError({code:"unavailable"}).includes("الإنترنت"));
    assert(api.friendlySaveError({code:"resource-exhausted"}).includes("المجاني"));
    assert(api.friendlySaveError(new Error("boom")).includes("boom"));
    ["showResultModal","تمت إضافة الإعلان","لم يُضف الإعلان — أكمل النواقص",
     "رابط وجهة https:// (اختياري)","markFieldErrors","field-err",
     "unhandledrejection","تعذّر حفظ التعديل","ownerAdAction"].forEach(x=>assert(html.includes(x),x));
  });


  t("روابط الإعلان: تطبيع https ليطابق قواعد Firestore تماماً", () => {
    assert.strictEqual(api.normalizeHttpsUrl("HTTPS://Example.com/x"), "https://Example.com/x");
    assert.strictEqual(api.normalizeHttpsUrl("https:example.com"), "https://example.com");
    assert.strictEqual(api.normalizeHttpsUrl("https:/example.com"), "https://example.com");
    assert.strictEqual(api.normalizeHttpsUrl("  https://example.com  "), "https://example.com");
    assert(api.isHttpsUrl(api.normalizeHttpsUrl("HTTPS://example.com")));
    assert(!api.isHttpsUrl("http://example.com"));
    assert(!api.isHttpsUrl("javascript:alert(1)"));
    assert(!api.isHttpsUrl("https://"));
    // القواعد: https غير حساسة للأحرف وصورة مرفوعة data:image محدودة الحجم
    assert(rules.includes("(?i)https://"));
    assert(rules.includes("adImageDataOk"));
    assert(rules.includes("data:image/(jpeg|png|webp);base64,"));
    assert(rules.includes("request.resource.data.get('imageData', '')"));
  });
  t("مسودة الإعلان: غير مفعلة ولا تظهر، وقائمة وتحرير وتفعيل وأرشفة", () => {
    const draft={title:"مسودة",active:false,draft:true,archived:false,startDate:"2026-12-13",endDate:"2027-01-15",price:50,paymentStatus:"paid"};
    assert(!api.adIsLive(draft,"2026-12-13"));
    assert.strictEqual(api.adStateLabel(draft,"2026-12-13"),"مسودة");
    ["حفظ كمسودة","مسودات الإعلانات","مسوداتي","ownerActivateDraftAd","activateMyDraftAd",
     "ownerEditAd","editMyAd","حفظ كمسودة","حُفظت المسودة"].forEach(x=>assert(html.includes(x),x));
    // قواعد انتقالات مسودة المشترك دون تعليم مدفوع مسدداً بنفسه
    assert(rules.includes("resource.data.get('draft', false) == true"));
    assert(rules.includes("إرسال مسودة مدفوعة للمالك"));
  });
  t("كاروسيل البنر: أكثر من إعلان متحرك، ومسودة ومنتهي وغير مسدد لا تظهر", () => {
    const ads=[
      {id:"1",title:"أ",active:true,draft:false,archived:false,startDate:"2026-12-01",endDate:"2027-01-01",price:50,paymentStatus:"paid"},
      {id:"2",title:"ب",active:true,draft:false,archived:false,startDate:"2026-12-02",endDate:"2027-01-01",price:0,paymentStatus:"unpaid"},
      {id:"3",title:"مسودة",active:true,draft:true,archived:false,startDate:"2026-12-01",endDate:"2027-01-01",price:50,paymentStatus:"paid"},
      {id:"4",title:"منتهي",active:true,draft:false,archived:false,startDate:"2026-11-01",endDate:"2026-12-01",price:50,paymentStatus:"paid"},
      {id:"5",title:"غير مسدد",active:true,draft:false,archived:false,startDate:"2026-12-01",endDate:"2027-01-01",price:50,paymentStatus:"unpaid"},
      {id:"6",title:"مؤرشف",active:true,draft:false,archived:true,startDate:"2026-12-01",endDate:"2027-01-01",price:50,paymentStatus:"paid"},
    ];
    assert.deepStrictEqual(api.carouselAds(ads,"2026-12-13").map(a=>a.id),["1","2"]);
    assert.strictEqual(api.clampBannerSpeed(0),5);
    assert.strictEqual(api.clampBannerSpeed(1),2);
    assert.strictEqual(api.clampBannerSpeed(99),30);
    assert.strictEqual(api.clampBannerSpeed(7),7);
    ["banner-carousel","banner-track","banner-arrow","banner-dot","initCarousels",
     "carouselMove","carouselGo","touchstart","touchend","bannerSpeedSec",
     "سرعة حركة الشريط","ownerSaveBannerSpeed"].forEach(x=>assert(html.includes(x),x));
  });


  t("تحقق استباقي: سرعة البنر وإعدادات وخطة تُرفض في النموذج قبل القاعدة", () => {
    assert(api.validateBannerSpeed(5).ok);
    ["",null,"abc",1,31,2.5].forEach(v=>assert(!api.validateBannerSpeed(v).ok,String(v)));
    // جذر رفض سرعة الحركة: supportedRouters كانت undefined فرفض Firestore المستند كله
    assert(Array.isArray(api.DEFAULT_SETTINGS.supportedRouters));
    assert(api.DEFAULT_SETTINGS.supportedRouters.length>0);
    assert.deepStrictEqual(api.firestoreSafeData({a:undefined,b:NaN,c:{d:1,e:undefined},f:[1,undefined,2]}),
      {c:{d:1},f:[1,2]});
    assert(api.validateSettingsInput(api.DEFAULT_SETTINGS).ok);
    assert(!api.validateSettingsInput(Object.assign({},api.DEFAULT_SETTINGS,{bannerSpeedSec:99})).ok);
    assert(!api.validateSettingsInput(Object.assign({},api.DEFAULT_SETTINGS,{annualDiscountPct:120})).ok);
    assert(!api.validatePlanInput({name:"",priceMonth:-1,annualDiscountPct:99,maxHomes:1.5,maxMembers:2,maxDevices:3}).ok);
    assert(api.validatePlanInput({name:"أ",priceMonth:12,annualDiscountPct:31,maxHomes:1,maxMembers:6,maxDevices:20}).ok);
    assert.strictEqual((html.match(/function bannerHtml\(\)/g)||[]).length,1);
    ["إعلان واحد سارٍ الآن","حركة الشريط والأسهم تبدأ عند إعلانين"].forEach(x=>assert(html.includes(x),x));
  });
  t("إصلاح تلقائي: قيم مرفوضة تُصحح لمطابقة القواعد مع تقرير صادق", () => {
    const a=api.autoFixAd({title:"إعلان",text:"نص",linkUrl:"http://x.example",imageUrl:"HTTPS:cdn.example/a.png",
      imageData:"data:image/gif;base64,AAAA",price:-5,paymentStatus:"x",
      startDate:"2027-01-15",endDate:"2026-12-13"});
    assert.strictEqual(a.data.linkUrl,"");
    assert.strictEqual(a.data.imageUrl,"https://cdn.example/a.png");
    assert.strictEqual(a.data.imageData,"");
    assert.strictEqual(a.data.price,0);
    assert.strictEqual(a.data.paymentStatus,"unpaid");
    assert(a.data.startDate<a.data.endDate);
    assert(a.fixes.length>=4);
    assert(api.validateAdInput(a.data,{owner:true}).ok);
    const st=api.autoFixSettings({extraAdFee:-1,annualDiscountPct:120,bannerSpeedSec:"",
      bannerText:"x".repeat(400),supportedRouters:undefined,promotions:[{name:"عرض",startsAt:"2027-01-02",endsAt:"2027-01-01",monthlyDiscountPct:99,yearlyDiscountPct:-1}]});
    assert.strictEqual(st.data.bannerSpeedSec,5);
    assert.strictEqual(st.data.annualDiscountPct,90);
    assert(Array.isArray(st.data.supportedRouters)&&st.data.supportedRouters.length>0);
    assert(api.validateSettingsInput(st.data).ok,JSON.stringify(st.unfixable));
    const pl=api.autoFixPlan({name:"خطة",priceMonth:-3,annualDiscountPct:200,maxHomes:1.6,maxMembers:"x",maxDevices:10});
    assert(api.validatePlanInput(pl.data).ok);
    assert(api.autoFixAd({title:""}).unfixable.length>0);
    ["إصلاح تلقائي وإعادة الحفظ","runAutoFix","autoFixButton","تم الإصلاح والحفظ بنجاح",
     "تعذر الإصلاح التلقائي الكامل"].forEach(x=>assert(html.includes(x),x));
  });

  t("PWA: manifest صالح وأيقونات 192/512 وmaskable وزر تثبيت وSW", () => {
    const manifest=JSON.parse(fs.readFileSync(path.join(root,"manifest.webmanifest"),"utf8"));
    assert.strictEqual(manifest.name,"شبكتي المنزلية");
    assert.strictEqual(manifest.display,"standalone");
    assert.strictEqual(manifest.start_url,"./index.html");
    assert.strictEqual(manifest.scope,"./");
    assert(manifest.theme_color&&manifest.background_color&&manifest.lang==="ar"&&manifest.dir==="rtl");
    const sizes=manifest.icons.map(i=>i.sizes+"/"+i.purpose);
    ["192x192/any","512x512/any","512x512/maskable"].forEach(s=>assert(sizes.includes(s),s));
    // أيقونات PNG مضمنة فعلاً بالأبعاد المعلنة (توقيع PNG + IHDR)
    manifest.icons.filter(i=>i.type==="image/png").forEach(i=>{
      const buf=Buffer.from(i.src.split(",")[1],"base64");
      assert.strictEqual(buf.slice(1,4).toString(),"PNG");
      const [w,h]=i.sizes.split("x").map(Number);
      assert.strictEqual(buf.readUInt32BE(16),w);assert.strictEqual(buf.readUInt32BE(20),h);
    });
    assert(fs.existsSync(path.join(root,"icon.svg")));
    const sw=fs.readFileSync(path.join(root,"sw.js"),"utf8");
    ["home-net-v1.19.11","skipWaiting","clients.claim","network-first","searchParams.has(\"check\")",
     "url.origin !== self.location.origin","caches.match(\"./index.html\")"].forEach(x=>assert(sw.includes(x),x));
    ["rel=\"manifest\"","apple-touch-icon","theme-color","📲 ثبّت التطبيق","beforeinstallprompt",
     "appinstalled","serviceWorker.register(\"sw.js\")","display-mode: standalone",
     "openInstallGuide","إضافة إلى Dock","إضافة إلى الشاشة الرئيسية"].forEach(x=>assert(html.includes(x),x));
    assert.strictEqual(api.detectInstallPlatform("Mozilla/5.0 (Windows NT 10.0) Chrome/130"),"windows");
    assert.strictEqual(api.detectInstallPlatform("Mozilla/5.0 (Macintosh; Intel Mac OS X) AppleWebKit Safari/605"),"mac-safari");
    assert.strictEqual(api.detectInstallPlatform("Mozilla/5.0 (Macintosh) Chrome/130 Safari/537"),"mac-chromium");
    assert.strictEqual(api.detectInstallPlatform("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0) Safari/604"),"ios");
    assert.strictEqual(api.detectInstallPlatform("Mozilla/5.0 (Linux; Android 15) Chrome/130"),"android");
    Object.values(api.INSTALL_GUIDES).forEach(g=>assert(g.title&&g.steps.length>=2));
  });
  t("ثيم من صورة: ألوان سائدة وثيم متناسق بتباين مقروء", () => {
    const px=[];
    for(let i=0;i<600;i++)px.push([11,93,78,255]);       // أخضر رمضاني سائد
    for(let i=0;i<300;i++)px.push([201,162,39,255]);     // ذهبي
    for(let i=0;i<100;i++)px.push([247,243,232,255]);    // كريمي
    for(let i=0;i<50;i++)px.push([0,0,0,0]);             // شفاف يُتجاهل
    const pal=api.dominantColorsFromPixels(px,5);
    assert(pal.length>=3,pal.join(","));
    const colors=api.themeColorsFromPalette(pal);
    ["primary","secondary","bg","card","text","button","buttonText"].forEach(k=>
      assert(/^#[0-9a-f]{6}$/.test(colors[k]),k+"="+colors[k]));
    assert(api.contrastRatio(colors.text,colors.bg)>=7,"text/bg "+api.contrastRatio(colors.text,colors.bg));
    assert(api.contrastRatio(colors.text,colors.card)>=7);
    assert(api.contrastRatio(colors.buttonText,colors.button)>=4.5);
    // صورة داكنة تنتج ثيماً داكناً مقروءاً أيضاً
    const dark=api.themeColorsFromPalette(["#101820","#1d3557","#c9a227"]);
    assert(api.contrastRatio(dark.text,dark.bg)>=7);
    assert(api.contrastRatio(dark.buttonText,dark.button)>=4.5);
    ["اصنع ثيماً من صورة","themeFromImageFile","themeFromImageUrl","dominantColorsFromPixels",
     "احفظ الثيم باسم المناسبة","ثيمات مناسباتي المحفوظة","شفافية زخرفة الأقسام",
     "تعتيم خلفية البطلة","crossOrigin"].forEach(x=>assert(html.includes(x),x));
  });
  t("ثيمات مناسبات: جاهزة وجدولة وعودة للسابق وأرشفة", () => {
    assert.deepStrictEqual(api.OCCASION_PRESETS.map(o=>o.id),["ramadan","eid-fitr","eid-adha","national"]);
    api.OCCASION_PRESETS.forEach(o=>{
      assert(api.contrastRatio(o.colors.text,o.colors.bg)>=4.5,o.id);
      assert(api.contrastRatio(o.colors.buttonText,o.colors.button)>=4.5,o.id);
    });
    const base=JSON.parse(JSON.stringify(api.DEFAULT_APPEARANCE));
    base.occasionThemes=[{id:"occ1",name:"رمضان",colors:api.OCCASION_PRESETS[0].colors,
      fonts:{heading:"amiri",body:"tajawal"},slogan:"🌙 رمضان مبارك",image:"",
      overlay:{opacity:20,dim:60,placement:"both"},
      startsAt:"2027-02-18",endsAt:"2027-03-20",archived:false,createdAt:""}];
    assert(api.occasionThemeActive(base.occasionThemes[0],"2027-03-01"));
    assert(!api.occasionThemeActive(base.occasionThemes[0],"2027-03-21"));
    const during=api.resolveOccasionAppearance(base,"2027-03-01");
    assert.strictEqual(during.colors.primary,api.OCCASION_PRESETS[0].colors.primary);
    assert.strictEqual(during.texts.slogan,"🌙 رمضان مبارك");
    assert.strictEqual(during.overlay.placement,"both");
    const after=api.resolveOccasionAppearance(base,"2027-03-21");
    assert.strictEqual(after.colors.primary,api.DEFAULT_APPEARANCE.colors.primary); // عودة للسابق
    base.occasionThemes[0].archived=true;
    assert.strictEqual(api.resolveOccasionAppearance(base,"2027-03-01").colors.primary,
      api.DEFAULT_APPEARANCE.colors.primary);
    // تطبيع يرفض صورة غير آمنة وفترة فاسدة دون كسر
    const norm=api.normalizeOccasionThemes([{name:"<b>عيد</b>",image:"javascript:alert(1)",
      startsAt:"x",endsAt:"2027-01-01",overlay:{opacity:999,dim:-5,placement:"x"}}]);
    assert.strictEqual(norm[0].image,"");assert.strictEqual(norm[0].startsAt,"");
    assert.strictEqual(norm[0].overlay.opacity,60);assert.strictEqual(norm[0].overlay.placement,"hero");
  });


  t("مدمج من NetGuard Pro: سرعة وفاتورة ضريبية ومجانية وإحصاء إعلانات وDNS", () => {
    assert.deepStrictEqual(api.subscriptionInvoice(100),{subtotal:100,tax:0,total:100});
    assert.strictEqual(api.speedVerdict(50).label,"جيدة جداً");
    assert(api.DEFAULT_PLANS.some(p=>p.id==="free"&&p.priceMonth===0));
    ["قياس سرعة اتصالك الآن","سجل قياساتك","فاتورة اشتراك","دون ضريبة قيمة مضافة",
     "المشاهدات:","النقرات:","رقابة أبوية فورية عبر DNS","countAdStat"]
      .forEach(x=>assert(html.includes(x),x));
    assert(rules.includes("hasOnly(['impressions', 'clicks'])"));
  });


  t("خدمات مميزة: صحة شبكة ورفيق نقطة اتصال وتغطية وتوقع وفوكس", () => {
    const h=api.networkHealthScore({mbps:50,unknownDevices:0,childrenWithoutLimits:0,quotaPct:40});
    assert.strictEqual(h.score,100);
    assert(api.networkHealthScore({mbps:2,unknownDevices:2}).score<60);
    const f=api.quotaForecast(50,100,15,30);
    assert.strictEqual(f.projectedGB,100); assert.strictEqual(f.willExceed,false);
    assert.strictEqual(api.quotaForecast(80,100,15,30).willExceed,true);
    ["خدمات مميزة صُممت لتريحك","رفيق نقطة اتصالك","درجة صحة شبكتك","رادار الأجهزة الغريبة",
     "خريطة تغطية بيتك","توقع نفاد باقتك","وضع التركيز","تقرير الأسرة بواتساب"]
      .forEach(x=>assert(html.includes(x),x));
  });


  t("دعوة التجربة أعلى الصفحة وعند الاشتراك فقط", () => {
    assert(!html.includes("trialCtaHtml"));
    assert(!html.includes("ابدأ تجربتك المجانية"));
    assert(html.includes("طلب اشتراك — تجربة مجانية"));
  });


  t("كل رسالة منبثقة ولا صمت عند الخطأ", () => {
    assert(!html.includes("alert("));
    assert(!/[^A-Za-z]confirm\(/.test(html));
    ["function notify(","function confirmAsync(","unhandledrejection","حدث خطأ"]
      .forEach(x=>assert(html.includes(x),x));
  });


  t("وقت وتاريخ مباشر أعلى المنصة", () => {
    ["liveClock","tickLiveClock","islamic-umalqura","setInterval(tickLiveClock,1000)"]
      .forEach(x=>assert(html.includes(x),x));
  });


  t("تقسيم الخدمات حسب الباقة وثيمات المناسبات", () => {
    assert.strictEqual(api.planAllows("free","basic"),false);
    assert.strictEqual(api.planAllows("family","basic"),true);
    assert.strictEqual(api.planAllows("smallbiz","family"),true);
    assert(api.PLAN_SERVICES.length>=12);
    ["مواصفات الباقات — كل خدمة وباقتها","عيد الفطر","عيد الأضحى","رمضان المبارك","requirePlan"]
      .forEach(x=>assert(html.includes(x),x));
  });


  t("أقرب وقت صلاة بطريقة أم القرى", () => {
    const t=api.prayerTimes(new Date(2026,11,13),26.4,50.1,3);
    assert(t["الفجر"]>4&&t["الفجر"]<6.5,JSON.stringify(t));
    assert(t["المغرب"]>16.5&&t["المغرب"]<18.5);
    assert(Math.abs(t["العشاء"]-t["المغرب"]-1.5)<0.01);
    const n=api.nextPrayerInfo(new Date(2026,11,13,12,0),26.4,50.1,3);
    assert.strictEqual(n.name,"العصر");
    ["nextPrayer","أقرب وقت صلاة"].forEach(x=>assert(html.includes(x),x));
  });


  t("توحيد 1.17.0: بيانات تواصل افتراضية فورية ومشاريع دون مالية", () => {
    assert.strictEqual(api.DEFAULT_CONTACT.mobile, "+966564982296");
    assert.strictEqual(api.DEFAULT_CONTACT.email, "halshuhib@gmail.com");
    assert(api.DEFAULT_CONTACT.instagram.includes("halshuhiyb"));
    assert(api.DEFAULT_CONTACT.facebook.includes("halshuhiyb2"));
    assert.strictEqual(api.CONTACT_SERVICES.length, 4);
    assert(!JSON.stringify(api.CONTACT_SERVICES).includes("finance"));
    assert.strictEqual(api.normalizeContact({mobile:"bad"}).mobile, "+966564982296");
    assert(api.validateContactInput(api.DEFAULT_CONTACT).length === 0);
    assert(api.validateContactInput({mobile:"05",email:"x"}).length >= 2);
    ["platform/contact","من خدماتنا","مشاريعنا","contactFooterHtml"].forEach(x=>assert(html.includes(x),x));
    assert(rules.includes("match /platform/contact"));
  });

  t("توحيد: كوبون بمدة أيام أقلها 5 وافتراضي بلا خصم ومخفي ونطاق باقة", () => {
    assert.strictEqual(api.couponExpiryFromDays(3, "2026-12-16"), "2026-12-21");
    assert(api.validateCouponInput({code:"AHLAN20",pct:20,days:4}).length >= 1);
    assert(api.validateCouponInput({code:"AHLAN20",pct:20,days:30}).length === 0);
    const coupons=[{code:"FAM20",pct:20,planId:"family",active:true,expiresAt:"2027-01-01"},
      {code:"HIDDEN10",pct:10,planId:"all",hidden:true,active:true,expiresAt:"2027-01-01"},
      {code:"OLD",pct:50,planId:"all",active:true,expiresAt:"2020-01-01"}];
    assert.strictEqual(api.visibleCoupons(coupons,"family","2026-12-16").length, 1);
    assert(api.applyCoupon(coupons,"hidden10","basic",12,"2026-12-16",false).ok);
    assert(!api.applyCoupon(coupons,"FAM20","basic",12,"2026-12-16",false).ok);
    assert(!api.applyCoupon(coupons,"OLD","basic",12,"2026-12-16",false).ok);
    assert(!api.applyCoupon(coupons,"FAM20","family",24,"2026-12-16",true).ok);
    const r=api.applyCoupon(coupons,"FAM20","family",24,"2026-12-16",false);
    assert(r.ok && r.price === 19.2);
    ["بلا خصم","applyCouponUi","platform/coupons"].forEach(x=>assert(html.includes(x),x));
  });

  t("توحيد: إحالة كود فقط 10 أيام وحد 5 ومنع غير المدفوع والمنتهي", () => {
    assert(/^REF-[A-Z0-9]{5}-[A-Z0-9]{5}$/.test(api.referralCodeFor("abc123xyz789")));
    const future=new Date(Date.now()+86400000*30).toISOString();
    assert(api.referralEligible({planId:"family",paidExpiresAt:future,usedCount:2}).ok);
    assert.strictEqual(api.referralEligible({planId:"family",paidExpiresAt:future,usedCount:2}).remaining, 3);
    assert(!api.referralEligible({planId:"free",paidExpiresAt:future,usedCount:0}).ok);
    assert(!api.referralEligible({planId:"family",paidExpiresAt:future,usedCount:5}).ok);
    assert(!api.referralEligible({planId:"family",paidExpiresAt:"2020-01-01",usedCount:0}).ok);
    assert(!api.referralEligible(null).ok);
    assert.strictEqual(api.REFERRAL_DAYS, 10);
    ["referralCodes","referrals","كود إحالتك"].forEach(x=>assert(html.includes(x),x));
    assert(rules.includes("match /referralCodes/{code}"));
    assert(rules.includes("resource.data.uid != request.auth.uid"));
  });

  t("توحيد: تذاكر وبريد داخلي وجرس وخزنة ومساعد وسياسات", () => {
    ["supportTickets","messages","notifications","assistantLinks","bellBtn","updateBell",
     "خزنة بيانات مودمك","اربط شبكتي تلقائياً","home-net-assistant.bat","أدلة المودمات",
     "خدمات الألياف","مساعد الإعداد المحلي","familyReportPdf","openPolicies",
     "downloadDocs","UNIFY_POLICIES"].forEach(x=>assert(html.includes(x),x));
    ["match /supportTickets/{id}","match /messages/{id}","match /notifications/{id}",
     "match /assistantLinks/{code}","match /platform/coupons"].forEach(x=>assert(rules.includes(x),x));
    assert(api.UNIFY_POLICIES.length >= 8);
    assert(JSON.stringify(api.UNIFY_POLICIES).includes("لا محتوى تصفح"));
    assert(api.fiberVerdict(300,290).label.includes("ممتاز"));
    assert(api.fiberVerdict(0,10).ok === false);
    assert(Object.keys(api.MODEM_GUIDES).length >= 5);
    assert(Object.keys(api.SETUP_HELP).length >= 5);
    assert(/^HN-[A-Z0-9]{5}-[A-Z0-9]{5}$/.test(api.subscriptionNoFor("abc123xyz789")));
    assert.strictEqual(api.daysLeft("2026-12-23","2026-12-16"), 7);
  });

  t("توحيد: مالية شبكتي كما هي والمالك خارج التواصل", () => {
    const prices=Object.fromEntries(api.DEFAULT_PLANS.map(p=>[p.id,p.priceMonth]));
    assert.deepStrictEqual(prices,{free:0,basic:12,family:24,smallbiz:60});
    const rows=api.contactRows(
      [{id:"o",name:"مالك",ownerFree:true,contactEmail:"o@x.sa",marketingConsent:true},
       {id:"a",name:"مشترك",contactEmail:"a@x.sa",marketingConsent:true}],
      [],api.DEFAULT_PLANS,"all","",false);
    assert.strictEqual(rows.length,1);
    assert.strictEqual(rows[0].tenant.id,"a");
  });

  console.log("\n" + passed + " اختباراً ناجحاً");
})().catch(e => { console.error("✗", e); process.exit(1); });
