// انحدار إقلاع ملفات .bat: علامة بداية PowerShell يجب ألا تظهر حرفيًا
// داخل سطر الإقلاع، وإلا وجدها البحث أولًا ونفّذ بقايا السطر (ParserError
// في لقطة حسين 2026-12-17 19:14). الاستخراج هنا يحاكي split في PowerShell.
const fs=require('fs'),assert=require('assert'),path=require('path');
const root=__dirname+'/..';
const marker='#PS'+'START';
const files=fs.readdirSync(root+'/assistant').filter(f=>f.endsWith('.bat')).sort();
assert(files.includes('modem-check.bat')&&files.includes('home-agent.bat'),'published bat files present');
let checks=0;
for(const f of files){
  const buf=fs.readFileSync(path.join(root,'assistant',f));
  const s=buf.toString('utf8');
  assert(!/(?<!\r)\n/.test(s)&&s.endsWith('\r\n'),f+' CRLF complete'); checks++;
  assert(!s.includes("IndexOf('"+marker+"')")&&!s.includes('IndexOf("'+marker+'")'),f+' no direct IndexOf marker'); checks++;
  const at=s.indexOf(marker);
  assert(at>-1,f+' marker exists'); checks++;
  const before=s.slice(0,at);
  assert(!before.includes(marker),f+' marker not in bootstrap'); checks++;
  // سطر العلامة وحده على سطر مستقل
  assert(/(^|\r\n)#PSSTART\r\n/.test(s),f+' marker own line'); checks++;
  const extracted=s.split(marker,2)[1];
  assert(extracted.startsWith('\r\n'),f+' extraction starts after marker line'); checks++;
  const first=extracted.split('\r\n').map(x=>x.trim()).find(Boolean);
  assert(first&&!first.includes('Invoke-Expression')&&!first.includes('powershell -NoProfile'),f+' first executed line is PS section: '+first); checks++;
  assert(before.includes("('#PS'+'START')"),f+' bootstrap splits marker literal'); checks++;
}
const check=fs.readFileSync(root+'/assistant/modem-check.bat','utf8');
const extracted=check.split(marker,2)[1];
assert(extracted.includes("$Portal='https://halshuhib.github.io/home-net/'"),'modem-check portal URL'); checks++;
assert(!/Read-Host|Get-Credential/.test(extracted),'modem-check asks no password'); checks++;
const agent=fs.readFileSync(root+'/assistant/home-agent.bat','utf8');
assert(agent.split(marker,2)[1].trimStart().startsWith("$ErrorActionPreference='SilentlyContinue'"),'home-agent extraction first line'); checks++;
const html=fs.readFileSync(root+'/index.html','utf8');
assert(html.includes('1.19.13'),'portal version 1.19.13'); checks++;
assert(html.includes('assistant/modem-check.bat?v=1.19.13'),'fresh modem-check download'); checks++;
console.log('bat bootstrap regression OK: '+files.length+' files, '+checks+' checks');
