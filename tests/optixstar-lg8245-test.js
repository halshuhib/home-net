// 1.19.24 / home-agent-17: LG8245X6-10 V500R022C10SPC200 login +
// Wi-Fi Filtering per SSID only. The global MAC filter is
// known-unsupported on SSID5 (listed but Online) and must never be
// used. Fixture: authenticated index links to the Wi-Fi Filtering
// page (discovered from session links, never guessed); selector form
// with SSID1/SSID5, blacklist mode, enable, add/delete. Static checks
// pin the agent gates; no password is saved unverified.
const fs=require('fs'),assert=require('assert'),net=require('net');
const idx=fs.readFileSync(__dirname+'/../index.html','utf8');
const batBuf=fs.readFileSync(__dirname+'/../assistant/home-agent.bat');
const bat=batBuf.toString('utf8');
assert(idx.includes('APP_VERSION="1.19.24"'),'portal version');
assert(idx.includes('assistant/home-agent.bat?v=1.19.24'),'fresh bat url');
assert(idx.includes('BLOCK_AGENT_MIN_VERSION=17'),'preflight requires home-agent-17');
assert(bat.includes("agentVersion=(FsStr 'home-agent-17')"),'agent 17');
assert(batBuf.toString('binary').split('\n').every((l,i,a)=>i===a.length-1||l.endsWith('\r')),'CRLF preserved');
for(const s of ['function Get-OptiXstarFingerprint','function Connect-OptiXstar','function Test-OptiXstarLogin',
  'function Invoke-OptiXstarWifiFiltering','function Find-OptiXstarWifiFiltering',
  'function Get-WifiFilteringMapping','function Get-WifiFilteringState',
  '/asp/GetRandCount.asp',"'/login.cgi'",'UserName=','PassWord=','Language=english','x.X_HW_Token=',
  'Network connection status','V500R022C10SPC200','LG8245X6-10','اسم المستخدم غالباً user',
  'scope=per-ssid-dual','ssid1InList=','ssid5NoReply='])
  assert(bat.includes(s),'bat contains '+s);
for(const s of ['function Invoke-OptiXstarMacFilter','/html/bbsp/macfilter/macfilter.asp',
  '/html/bbsp/macfilter/add.cgi','stMacFilter','function Invoke-HuaweiMacFilter','function Invoke-ZteMacFilter'])
  assert(!bat.includes(s),'global/blind adapter removed: '+s);
assert.strictEqual(bat.split("'/login.cgi'").length-1,1,'one OptiXstar login attempt');
const testLogin=bat.slice(bat.indexOf('function Test-ModemLogin'),bat.indexOf('function Get-ModemIdentity'));
assert(testLogin.includes('Get-OptiXstarFingerprint'),'fingerprint first');
assert(!bat.includes('function Test-HuaweiLogin'),'no blind adapters');
assert(testLogin.includes("kind='unreachable'"),'unreachable distinct');
assert(testLogin.includes('لم نجرّب كلمة المرور'),'unproven: password not tried');
const prompt=bat.slice(bat.indexOf('function Prompt-ModemCred'),bat.indexOf('function Sha256Hex'));
assert(prompt.indexOf('Test-ModemLogin $cred')<prompt.indexOf('Save-ModemCred $cred.user $cred.pass'),'check before save');
assert(prompt.indexOf('if($check.ok)')<prompt.indexOf('Save-ModemCred $cred.user $cred.pass'),'save only on ok');
assert(!/Log[^\n]*cred\.pass/.test(bat),'password never logged');
assert(bat.includes('ConvertFrom-SecureString'),'DPAPI local encryption kept');
const adapter=bat.slice(bat.indexOf('function Invoke-OptiXstarWifiFiltering'),bat.indexOf('# --- Block scope verification'));
assert(adapter.includes("V500R022C10SPC200"),'firmware gate in adapter');
assert(adapter.includes('القائمة البيضاء'),'whitelist never switched silently');
assert(adapter.includes('addedSsid1'),'rollback scope tokens');

// ---- Fixture modem: Wi-Fi Filtering per SSID via discovered link ----
const LOGIN_PAGE='<html><title>LG8245X6-10</title><input id="txt_Username"><input id="txt_Password"></html>';
const INDEX_PAGE='<html>LG8245X6-10 V500R022C10SPC200 user Logout Network connection status: normal'
  +'<a href="/html/wlan/wififiltering.asp">Wi-Fi Filtering</a></html>';
const lists={SSID1:[],SSID5:[]}; let enabled={SSID1:'0',SSID5:'0'};
const requested=[];
function filterPage(sel){
  const rows=lists[sel].map(m=>`<tr><td>${sel}</td><td>${m}</td></tr>`).join('');
  return `<html>LG8245X6-10 V500R022C10SPC200 Wi-Fi Filtering ${sel}`
    +`<form method="post" action="/html/wlan/wififiltering.asp">`
    +`<select name="SsidSelect"><option value="SSID1"${sel==='SSID1'?' selected':''}>SSID1</option>`
    +`<option value="SSID5"${sel==='SSID5'?' selected':''}>SSID5</option></select>`
    +`<select name="FilterMode"><option value="blacklist" selected>Blacklist</option><option value="whitelist">Whitelist</option></select>`
    +`<input type="checkbox" name="FilterEnable" value="1"${enabled[sel]==='1'?' checked':''}>`
    +`<input type="text" name="MacAddress"><input type="hidden" name="x.X_HW_Token" value="${'b'.repeat(40)}">`
    +`<input type="submit" name="AddBtn" value="Add"><input type="submit" name="DelBtn" value="Delete">`
    +`</form><table>${rows}</table></html>`;
}
let tokenSeq=0;
const server=net.createServer(sock=>{
  sock.setEncoding('utf8'); let buf='',myToken=null,authed=false;
  sock.on('data',d=>{ buf+=d;
    while(true){
      const he=buf.indexOf('\r\n\r\n'); if(he<0)break;
      const head=buf.slice(0,he); const m=head.match(/Content-Length: (\d+)/i);
      const len=m?Number(m[1]):0;
      if(buf.length<he+4+len)break;
      const body=buf.slice(he+4,he+4+len); buf=buf.slice(he+4+len);
      const [method,path]=head.split('\r\n')[0].split(' ');
      requested.push(method+' '+path);
      const send=(code,txt,extra='')=>sock.write(`HTTP/1.1 ${code} OK\r\nContent-Type: text/html\r\nContent-Length: ${Buffer.byteLength(txt)}\r\n${extra}\r\n${txt}`);
      const params=new URLSearchParams(body);
      if(method==='GET'&&path==='/index.asp') send(200,authed?INDEX_PAGE:LOGIN_PAGE);
      else if(method==='POST'&&path==='/asp/GetRandCount.asp'){ myToken='a'.repeat(31)+(++tokenSeq); send(200,'\ufeff'+myToken); }
      else if(method==='POST'&&path==='/login.cgi'){
        const ok=params.get('x.X_HW_Token')===myToken&&params.get('UserName')==='user'&&
          Buffer.from(params.get('PassWord')||'','base64').toString()==='correct-horse';
        myToken=null;
        if(ok){ authed=true; send(200,INDEX_PAGE,'Set-Cookie: Cookie=sid=SID1:Language:english:id=1; path=/\r\n'); }
        else send(200,LOGIN_PAGE);
      }
      else if(path==='/html/wlan/wififiltering.asp'){
        if(!authed){send(200,LOGIN_PAGE);continue;}
        const sel=params.get('SsidSelect')||'SSID1';
        if(method==='POST'&&params.has('AddBtn')){
          if(params.get('FilterMode')==='blacklist'&&params.get('FilterEnable')==='1'){
            enabled[sel]='1'; const mac=params.get('MacAddress');
            if(mac&&!lists[sel].includes(mac))lists[sel].push(mac);
          }
        }else if(method==='POST'&&params.has('DelBtn')){
          const mac=params.get('MacAddress');
          lists[sel]=lists[sel].filter(x=>x!==mac);
        }
        send(200,filterPage(sel));
      }
      else send(404,'not found');
    }
  });
});
function rawClient(port){
  return new Promise((resolve,reject)=>{
    const sock=net.connect(port,'127.0.0.1');
    let buf=Buffer.alloc(0),waiter=null;
    sock.on('data',d=>{buf=Buffer.concat([buf,d]); if(waiter)waiter();});
    sock.on('error',e=>{if(waiter)waiter();reject(e);});
    sock.on('connect',()=>resolve({
      close:()=>sock.destroy(),
      async req(method,path,body='',cookie=''){
        sock.write(`${method} ${path} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: keep-alive\r\n${cookie?'Cookie: '+cookie+'\r\n':''}${method==='POST'?'Content-Type: application/x-www-form-urlencoded\r\nContent-Length: '+Buffer.byteLength(body)+'\r\n':''}\r\n${body}`);
        while(true){
          const he=buf.indexOf('\r\n\r\n');
          if(he>=0){const m=buf.slice(0,he).toString().match(/Content-Length: (\d+)/i);const len=m?Number(m[1]):0;
            if(buf.length>=he+4+len){const head=buf.slice(0,he).toString(),txt=buf.slice(he+4,he+4+len).toString();buf=buf.slice(he+4+len);
              return{status:Number(head.split(' ')[1]),head,body:txt};}}
          await Promise.race([new Promise(r=>waiter=r),new Promise((_,rej)=>setTimeout(()=>rej(new Error('fixture timeout '+method+' '+path)),3000))]); waiter=null;
        }
      }}));
  });
}
async function loginAttempt(port,user,pass){
  const c=await rawClient(port);
  const fp=await c.req('GET','/index.asp');
  assert(fp.body.includes('LG8245X6-10')&&fp.body.includes('txt_Username'),'fingerprint fixture');
  const tok=(await c.req('POST','/asp/GetRandCount.asp')).body.replace(/^\ufeff/,'').trim();
  const form=new URLSearchParams({UserName:user,PassWord:Buffer.from(pass).toString('base64'),Language:'english','x.X_HW_Token':tok}).toString();
  const login=await c.req('POST','/login.cgi',form,'Cookie=sid=Language:english:id=1');
  const sid=(login.head.match(/sid=([^;:]+)/)||[])[1];
  const idx=await c.req('GET','/index.asp','',sid?`Cookie=sid=${sid}:Language:english:id=1`:'');
  return{c,sid,idx};
}
(async()=>{
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  const port=server.address().port;
  let a=await loginAttempt(port,'user','wrong');
  assert(!a.sid&&a.idx.body.includes('txt_Username'),'wrong password rejected');
  a.c.close();
  a=await loginAttempt(port,'user','correct-horse');
  assert(a.sid&&a.idx.body.includes('Logout'),'correct login verified');
  assert(a.idx.body.includes('/html/wlan/wififiltering.asp'),'filtering page discovered from session link');
  const cookie=`Cookie=sid=${a.sid}:Language:english:id=1`;
  const mac1='AA:BB:CC:DD:EE:01',mac5='AA:BB:CC:DD:EE:05';
  for(const [sel,mac] of [['SSID1',mac1],['SSID5',mac5]]){
    await a.c.req('POST','/html/wlan/wififiltering.asp',
      new URLSearchParams({SsidSelect:sel,FilterMode:'blacklist',FilterEnable:'1',MacAddress:mac,AddBtn:'Add','x.X_HW_Token':'b'.repeat(40)}).toString(),cookie);
  }
  for(const [sel,mac] of [['SSID1',mac1],['SSID5',mac5]]){
    const page=await a.c.req('POST','/html/wlan/wififiltering.asp',
      new URLSearchParams({SsidSelect:sel}).toString(),cookie);
    assert(page.body.includes(mac)&&page.body.includes('checked'),sel+' listed+enabled by re-read');
  }
  for(const [sel,mac] of [['SSID1',mac1],['SSID5',mac5]]){
    await a.c.req('POST','/html/wlan/wififiltering.asp',
      new URLSearchParams({SsidSelect:sel,FilterMode:'blacklist',MacAddress:mac,DelBtn:'Delete','x.X_HW_Token':'b'.repeat(40)}).toString(),cookie);
    const page=await a.c.req('POST','/html/wlan/wififiltering.asp',
      new URLSearchParams({SsidSelect:sel}).toString(),cookie);
    assert(!page.body.includes(mac),sel+' unblock verified by re-read');
  }
  assert(!requested.some(r=>r.includes('macfilter')),'global filter path never requested');
  a.c.close(); server.close();
  await assert.rejects(rawClient(port),'unreachable fixture refuses');
  console.log('1.19.24 OptiXstar LG8245X6-10 Wi-Fi Filtering per-SSID fixture OK');
})().catch(e=>{console.error(e);process.exit(1);});
