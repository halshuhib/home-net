const fs=require('fs'),assert=require('assert');
const bat=fs.readFileSync(__dirname+'/../assistant/home-agent.bat','utf8');
const idx=fs.readFileSync(__dirname+'/../index.html','utf8');
assert(idx.includes('APP_VERSION="1.19.25"'));
assert(idx.includes('assistant/home-agent.bat?v=1.19.25'));
assert(idx.includes('Date.now()<=c.deadlineAt'),'stale commands not mirrored');
for(const s of ['function Invoke-ModemBlock','function Invoke-OptiXstarWifiFiltering','function Find-OptiXstarWifiFiltering','function Get-WifiFilteringMapping','function Prompt-ModemCred','ConvertFrom-SecureString','block_device','unblock_device','home-agent-17','HomeAgent-v8']) assert(bat.includes(s),s);
// لا محولات عمياء ولا فلتر عام
for(const s of ['function Invoke-HuaweiMacFilter','function Invoke-ZteMacFilter','api/wlan/mac-filter','goform_set_cmd_process','macfilter/macfilter'])
  assert(!bat.includes(s),'removed blind/global adapter: '+s);
assert(bat.includes('V500R022C10SPC200'),'firmware gate');
assert(bat.includes('تُحفظ مشفرة على هذا الكمبيوتر فقط'));
assert(idx.includes(String.raw`.replace(/\r\n/g,'\n').replace(/\n/g,'\r\n')`),'installer converts bat to CRLF');
console.log('1.19.24 modem block adapter OK');
