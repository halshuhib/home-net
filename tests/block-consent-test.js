const fs=require('fs'),assert=require('assert');
const h=fs.readFileSync(__dirname+'/../index.html','utf8');
assert(h.includes('APP_VERSION="1.19.23"'));
assert(h.includes("docs.find(function(x){return x.agentStatus==='running'"),'prefer online agent');
assert(h.includes('Date.now()<=c.deadlineAt'),'pending mirrored only within deadline');
const bat=fs.readFileSync(__dirname+'/../assistant/home-agent.bat','utf8');
assert(bat.includes('Prompt-ModemCred | Out-Null')&&!bat.includes('if(-not (Get-ModemCred)){ Prompt-ModemCred'));
console.log('home block consent OK');