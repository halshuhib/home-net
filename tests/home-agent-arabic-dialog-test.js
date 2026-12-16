// 1.19.10: نتيجة عربية في نافذة ويندوز منبثقة RTL، لا معكوسة في النافذة السوداء.
// node tests/home-agent-arabic-dialog-test.js
"use strict";
const fs=require("fs"),path=require("path"),assert=require("assert");
const html=fs.readFileSync(path.join(__dirname,"..","index.html"),"utf8");
assert(html.includes('var APP_VERSION="1.19.10"'),"version 1.19.10");
assert(html.includes("assistant/home-agent.bat?v=1.19.10"),"fresh bat download url");
const sw=fs.readFileSync(path.join(__dirname,"..","sw.js"),"utf8");
assert(sw.includes("home-net-v1.19.10"),"service worker cache bumped");
const raw=fs.readFileSync(path.join(__dirname,"..","assistant","home-agent.bat"));
assert(raw.every((b,i)=>b!==0x0a||raw[i-1]===0x0d),"CRLF line endings only");
const bat=raw.toString("utf8");
const arabic=/[\u0600-\u06FF]/;
bat.split(/\r?\n/).forEach((line,i)=>{
  line.split(";").forEach(seg=>{
    if(/^\s*(echo\b|title\b)/i.test(seg)||/Write-Host/.test(seg))
      assert(!arabic.test(seg),"console line "+(i+1)+" has Arabic: "+seg);
  });
});
assert(!/pause/i.test(bat),"no press-any-key wait after the dialog");
assert(bat.includes("function Show-ArabicDialog"),"dialog helper");
assert(bat.includes("MessageBoxOptions]::RightAlign"),"right aligned");
assert(bat.includes("MessageBoxOptions]::RtlReading"),"RTL reading");
assert(bat.includes("تم تثبيت مساعد المنزل وهو متصل"),"Arabic success dialog");
assert(bat.includes("لم يكتمل تثبيت مساعد المنزل"),"Arabic failure dialog");
assert(bat.includes("غير مهيأة لحسابك بعد"),"Arabic unconfigured dialog");
assert.strictEqual((bat.match(/Show-ArabicDialog/g)||[]).length ,6,"helper + 5 results incl. modem login success");
const hidden=bat.slice(bat.indexOf("# Hidden background loop"));
assert(!hidden.includes("Show-ArabicDialog"),"hidden loop stays silent");
assert(!hidden.includes("Write-Host"),"hidden loop prints nothing");
assert(bat.includes("اكتمل اكتشاف الراوتر والأجهزة"),"Arabic platform result kept");
assert(bat.includes("لم يُنفذ على المودم"),"honest block result kept");
// clear connection badge + automatic start, no manual run each time
assert(html.includes('id="homeAgentConnectionBadge"'),'connection badge');
['🟢 متصل بالنظام الآن','🔴 غير متصل بالنظام — لم يُثبّت بعد','🟠 غير متصل بالنظام الآن',
 'آخر نبضة ','لا حاجة لتشغيله كل مرة','سيعود الاتصال وحده تلقائياً']
 .forEach(t=>assert(html.includes(t),t));
assert(bat.includes('function Ensure-Autostart'),'autostart helper');
assert(bat.includes('CurrentVersion\\Run'),'HKCU Run autostart');
assert(bat.includes('CreateShortcut($ShortcutPath)'),'startup shortcut autostart');
assert(bat.includes('function Remove-Autostart'),'autostart removal on stop');
assert((bat.match(/Ensure-Autostart/g)||[]).length>=3,'installer + hidden self-heal');
assert(bat.includes('Checking connection'),'waits for first heartbeat');
assert(bat.includes('متصل بالنظام الآن 🟢'),'connected success dialog');
assert(bat.includes('Threading.Mutex'),'single hidden copy');
console.log("✓ مساعد المنزل: عربية RTL في نافذة منبثقة، لا عربية معكوسة في النافذة السوداء");
