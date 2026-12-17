// 1.19.22 أزرار اعتماد/رفض ظاهرة داخل صف كل جهاز بانتظار الاعتماد
// في جدول إدارة الأجهزة نفسه، مع تحذير قبل القرار ونتيجة بعده.
"use strict";
const fs=require("fs"),path=require("path"),assert=require("assert");
const html=fs.readFileSync(path.join(__dirname,"..","index.html"),"utf8");
assert(html.includes('var APP_VERSION="1.19.22"'),"version 1.19.22");
const dh=html.slice(html.indexOf("function deviceRowHtml("),html.indexOf("function filterDeviceRows("));
assert(html.includes("devicesSectionsHtml()"),"devices page uses expandable rows");
assert(dh.includes('d.approvalStatus==="pending"'),"pending gate in device row");
assert(dh.includes("approveDevice('${esc(d.id)}')"),"approve button in device row");
assert(dh.includes("rejectDevice('${esc(d.id)}')"),"reject button in device row");
assert(dh.includes("✓ اعتماد الجهاز")&&dh.includes("رفض وأرشفة"),"visible arabic labels");
// Warning + result for both outcomes (existing handlers reused).
assert(html.includes("سيُعد جهازاً موثوقاً على شبكتك"),"approve warning");
assert(html.includes("وأرشفته؟ لن يُعد موثوقاً"),"reject warning");
assert(html.includes("وصار موثوقاً"),"approve result");
assert(html.includes("وأُرشف دون حذف"),"reject result");
console.log("✓ device approval buttons in expandable device rows");
