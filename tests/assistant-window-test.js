const fs=require('fs');
const idx=fs.readFileSync(process.env.HOME+'/workspace/projects/home-net/index.html','utf8');
const bat=fs.readFileSync(process.env.HOME+'/workspace/projects/home-net/assistant/home-net-assistant.bat','utf8');
const a=(x,m)=>{if(!x)throw new Error(m)};
a(idx.includes('APP_VERSION="1.18.6"'),'version');
// Generated assistant (what the user downloads) carries the same guarantees.
for(const [label,text] of [['index-generated',idx],['standalone-bat',bat]]){
  a(text.includes('RESULT: SUCCESS')&&text.includes('RESULT: NOT COMPLETED'),label+' wrapper result');
  a(text.includes('pause >nul'),label+' unconditional pause');
  a(!text.includes('if errorlevel 1'),label+' pause not gated on errorlevel');
  a(text.includes('trap {')&&text.includes('RESULT: FAILED'),label+' trap failure banner');
  a(text.includes('RESULT: NOT SENT')&&text.includes('exit 2'),label+' not-sent banner');
  a(text.includes('No network gateway found'),label+' no-gateway explicit');
  a(!text.includes("Read-Host '  Press Enter to close"),label+' no double Enter gate');
}
a(idx.includes('ستبقى نافذته مفتوحة'),'platform tells user window stays open');
console.log('home-net assistant window OK');
