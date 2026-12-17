# مصفوفة دعم المودمات — مرحلة السعودية والخليج الأولى (1.19.24 / home-agent-17)

سياسة واحدة مع «حِصن الشبكة»: لا تعميم من طراز/برنامج/حساب/SSID/مسار إلى
آخر، ولا قيمة وهمية (قيمة حقيقية مقروءة أو `--`)، ولا ادعاء «مدعوم كلياً»
غير مثبت. التصميم والمالية لم يتغيرا في هذه المرحلة.

## عقد قدرات المحول الموحد
مصدر الحقيقة `ADAPTER_CAPABILITIES` في `index.html` (كتلة PURE)، وكل مدخل:
`vendor, interfaceFamily, model, firmware, provider, accountRole,
operatingMode, scope, effect, coverage, listLimit, disconnect,
supportState, partialScope, note`.

- `scope`: ‏`per-ssid` / `band` / `global` / `parental`.
- `effect`: ‏`association-denied` / `internet-only` / `unproven`.
- `coverage`: مجموعة جزئية من `2.4, 5, 6, guest, ethernet, mesh-extender, ipv6`.
- `listLimit`: عدد موجب مقروء أو `null` لغير المقروء.
- `disconnect`: ‏`immediate` / `reconnect` / `unproven`.
- `supportState` ثلاث فقط: `supported-proven` / `known-unsupported` /
  `unknown`. أي `supported-proven` مع effect أو disconnect بقيمة
  `unproven` يُنزَّل تلقائياً إلى `unknown`، واختلاف firmware/provider/
  accountRole/operatingMode/interfaceFamily عن الموثق ينزّل الإثبات.
- القيم القديمة `full/partial/unsupported` كلها تصبح `unknown`؛ قائمة
  مالك مخصصة لا تستطيع اختلاق إثبات.

**حالياً لا يوجد أي طراز `supported-proven`.**

## مصفوفة P0 (كلها unknown غير مثبتة)
| الشركة | الطراز | الحالة |
|---|---|---|
| Huawei | LG8245X6 | unknown |
| Huawei | DG8245W2 | unknown |
| Huawei | DG8245V | unknown |
| Huawei | HG8245Q | unknown |
| Huawei | HG8245T | unknown |
| Huawei | HG8245W5 | unknown |
| Nokia | G-240W-B | unknown |
| Nokia | I-240W-A | unknown |
| Huawei | H155-381 | unknown |
| Huawei | H155-382 | unknown |
| Huawei | H155-383 | unknown |

إضافة: Huawei H122-373 وH112-372 حالتهما `unknown` (أُلغي ادعاء full السابق).

## LG8245X6-10 — نطاق جزئي فقط
- البرنامج الموثق `V500R022C10SPC200`، حساب `user`، وضع `ont-router`،
  عائلة واجهة `OptiXstar .asp`.
- الفلتر العام `scope=global`: ‏`known-unsupported` على SSID5 — أدرج الجهاز
  وفعّل الفلترة وبقي Online والإنترنت يعمل (اختبار حسين الحي 2026-12-17).
  لا يُستخدم طريقاً للحظر أبداً.
- ‏Wi-Fi Filtering لكل SSID ‏`scope=per-ssid`: ‏`unknown` بنطاق جزئي مرصود
  يدوياً على SSID5 فقط (Offline ثم شبك على الشبكة الثانية). محول قاعدتي
  SSID1+SSID5 معاً غير مثبت شاملاً حتى اختبار حسين الحي الشبكتين وخلف
  الموسع. الضيف والإيثرنت والموسع وIPv6 غير مشمولة بالإثبات.

## محول Wi-Fi Filtering في home-agent-17
- يكتشف صفحة Wi-Fi Filtering من روابط/قوائم/سكريبتات جلسة المودم المصادقة
  فقط (BFS حتى 25 صفحة)؛ لا تخمين أعمى لمسار أو نموذج. تعذر الاكتشاف أو
  غموض النموذج = فشل صريح عربي ولا كتابة.
- بوابات قبل أي كتابة: طراز LG8245X6-10 بالضبط، firmware بالضبط
  V500R022C10SPC200 (غير المقروء `--` يرفض)، حساب `user`، قائمتا SSID1
  وSSID5 مقروءتان، وضع blacklist في كلتيهما (whitelist يُرفض ولا يُبدَّل).
- قاعدتا SSID1 وSSID5 معاً دائماً، بـMAC كل شبكة إن عُرفا؛ إن لم يُعرفا
  معاً تُكتب القاعدة المعروفة في القائمتين وتبقى هوية الشبكة الأخرى غير
  مؤكدة (`macIdentity=single-mac`) ولا تُعرض النتيجة شاملة مثبتة.
- إثبات ثلاثي لكل SSID: إدراج + فلترة مفعلة/blacklist + غياب من عملاء
  المودم على تلك الواجهة + عدم رد بنفس MAC. الدليل `scope=per-ssid-dual`
  مع tokens لكل SSID؛ قاعدة شبكة واحدة أو دليل global قديم لا يثبت.
- إلغاء الحظر معاكس صريح من القائمتين مع إعادة قراءة؛ عند فشل الكتابة/
  الإثبات رجوع تلقائي فقط عمّا أضافه الأمر نفسه (`addedSsid1/addedSsid5`).
- غير OptiXstar: لا محولات عمياء (حُذفت Huawei HiLink وZTE goform للحظر
  وتجربة كلمة المرور)؛ فشل صريح وطلب تطوير ببصمة دون كلمة مرور.
- كلمة مرور المودم: لا تُجرَّب ولا تُحفظ إلا لـLG8245X6-10 بعد دخول فعلي
  ناجح بحساب user، ومشفرة محلياً على كمبيوتر العميل فقط.

## فحص الدعم قبل الاشتراك
مجاني دون حساب ودون كلمة مرور (`assistant/modem-check.bat` + واجهة البوابة):
بصمة بأقل بيانات — brand/model/firmware/provider/accountRole/operatingMode/
interfaceFamily/gateway وطبقات ONT/router/Mesh — وغير المقروء `--`.
النتيجة ثلاثية فقط، ولا `full` من بصمة وحدها. طلب تطوير الزائر لا يُرسل
إلا بموافقته الصريحة، ويشمل البصمة التقنية فقط دون password/username/
ssid/mac. المشترك يرسل تلقائياً دون تكرار.

## الخدمات المشتركة مقابل المعتمدة على محول
تعمل للكل في الواجهة: كشف/حضور بدليل ومصدر، تعمل الآن/ساكنة صفوف قابلة
للتوسيع، اعتماد/تنبيه جهاز جديد، حماية أسرة/بصمة شبكة، فحص دعم/طلب
تطوير، أحداث/تقارير/تصدير CSV، سرعة بحدودها (تنزيل متصفح هذا الجهاز على
اتصاله الحالي فقط)، إشعارات/تواصل، أرشفة لا حذف.
معتمدة على محول مثبت وتُوسم كذلك: الحظر وإلغاؤه، وتنفيذ إيقاف عضو/تشغيل
ضيوف على المودم. دون إثبات لا وعد بها.

## شروط ترقية أي طراز إلى supported-proven
طراز + interfaceFamily + firmware + provider + accountRole + operatingMode
+ scope + effect + coverage + listLimit + disconnect، كلها مقروءة، واختبار
حي ناجح لكل مسار مدّعى (كل SSID، وخلف الموسع إن ادُّعي، والضيف/الإيثرنت/
IPv6 إن ادُّعيت) بإثبات ثلاثي وإلغاء معاكس ورجوع تلقائي.

## اختبار حسين الحي المطلوب قبل أي وعد شامل
1. تحديث مساعد المنزل مرة واحدة (home-agent-17) بعد النشر بموافقته.
2. حظر جهاز على SSID1 وملاحظة انقطاعه فعلياً لا مجرد إدراجه.
3. حظر الجهاز نفسه/غيره على SSID5 وملاحظة الانقطاع وعدم انتقاله للشبكة الأخرى.
4. جهاز خلف الموسع: حظر وملاحظة النتيجة كما هي.
5. إلغاء الحظر والتأكد من عودة الاتصال.
حتى ينجح ذلك يبقى LG per-ssid ‏`unknown` غير مثبت شاملاً.
