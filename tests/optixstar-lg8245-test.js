// 1.19.22: LG8245X6-10 (Huawei OptiXstar, Zain) login + MAC filter.
// Fixture simulation of the modem .asp interface, including the X6
// behaviour where the one-time token is bound to the TCP connection
// that requested it, plus static checks that home-agent-11 implements
// the same sequence and never saves an unverified password.
const fs=require('fs'),assert=require('assert'),net=require('net');
const idx=fs.readFileSync(__dirname+'/../index.html','utf8');
const batBuf=fs.readFileSync(__dirname+'/../assistant/home-agent.bat');
const bat=batBuf.toString('utf8');
assert(idx.includes('APP_VERSION="1.19.22"'),'portal version');
assert(idx.includes('assistant/home-agent.bat?v=1.19.22'),'fresh agent download');
assert(idx.includes('BLOCK_AGENT_MIN_VERSION=15'),'preflight requires home-agent-15 scope proof');
assert(bat.includes("agentVersion=(FsStr 'home-agent-15')"),'agent 7');
assert(bat.includes('HomeAgent-v8'),'mutex v7');
assert(batBuf.toString('binary').split('\n').every((l,i,a)=>i===a.length-1||l.endsWith('\r')),'CRLF preserved');
for(const s of ['function Get-OptiXstarFingerprint','function Connect-OptiXstar','function Test-OptiXstarLogin',
  'function Invoke-OptiXstarMacFilter','function Get-OptiXstarMacFilterState',
  '/asp/GetRandCount.asp',"'/login.cgi'",'UserName=','PassWord=','Language=english','x.X_HW_Token=',
  'Cookie=body:Language:english:id=-1','Network connection status',
  '/html/bbsp/macfilter/macfilter.asp','/html/bbsp/macfilter/add.cgi','/html/bbsp/macfilter/del.cgi',
  '/html/bbsp/macfilter/set.cgi','x.SourceMACAddress=','x.MacFilterRight=1','x.MacFilterPolicy=0',
  'stMacFilter','hwonttoken','LG8245X6-10','اسم المستخدم غالباً user'])
  assert(bat.includes(s),'bat contains '+s);
// Exactly one credential submission path: no retry loop that could lock the panel.
assert.strictEqual(bat.split("'/login.cgi'").length-1,1,'one OptiXstar login attempt');
// Fingerprint routes OptiXstar before blind HiLink/ZTE attempts.
const testLogin=bat.slice(bat.indexOf('function Test-ModemLogin'),bat.indexOf('function Get-OptiXstarMacFilterState'));
assert(testLogin.indexOf('Get-OptiXstarFingerprint')<testLogin.indexOf('Test-HuaweiLogin'),'fingerprint first');
assert(testLogin.includes("kind='unreachable'")&&testLogin.includes('المودم لا يستجب'),'unreachable distinct');
assert(testLogin.includes("kind='unsupported'")&&testLogin.includes('غير مدعوم بعد'),'unsupported distinct');
assert(testLogin.includes('لا نقول إنها خاطئة'),'unknown never claims password wrong');
assert(testLogin.includes('شبكة أخرى'),'other-network guidance');
// Save only after verified login; dialog stays open on rejection.
const prompt=bat.slice(bat.indexOf('function Prompt-ModemCred'),bat.indexOf('function Sha256Hex'));
assert(prompt.indexOf('Test-ModemLogin $cred')<prompt.indexOf('Save-ModemCred $cred.user $cred.pass'),'check before save');
assert(prompt.indexOf('if($check.ok)')<prompt.indexOf('Save-ModemCred $cred.user $cred.pass'),'save only on ok');
const rejected=prompt.slice(prompt.indexOf("elseif($check.kind -eq 'rejected')"));
assert(rejected.includes('$ok.Enabled=$true')&&!rejected.slice(0,rejected.indexOf('}else{')).includes('$f.Close()'),'dialog stays open on wrong password');
assert(prompt.includes('قد يقفل المودم الدخول'),'lockout warning');
// Block adapter: whitelist refusal, re-read verification, rollback of own changes.
const macFn=bat.slice(bat.indexOf('function Invoke-OptiXstarMacFilter'),bat.indexOf('function Invoke-HuaweiMacFilter'));
assert(macFn.includes("if($st.mode -eq '1')")&&macFn.includes('القائمة البيضاء'),'whitelist never switched silently');
assert(macFn.includes('إعادة قراءة قائمة المودم لم تثبت الحظر'),'block verified by re-read');
assert(macFn.includes('optixstar rollback'),'rollback present');
assert(bat.includes('غير متاحة لحسابك الحالي'),'unproven control fails explicitly');
assert(!/Log[^\n]*cred\.pass/.test(bat),'password never logged');
assert(bat.includes('ConvertFrom-SecureString'),'DPAPI local encryption kept');

// ---- Fixture modem ----
const LOGIN_PAGE='<html><title>LG8245X6-10</title><input id="txt_Username"><input id="txt_Password"></html>';
const INDEX_PAGE='<html>LG8245X6-10 Fast Setting | user | Logout Network connection status: normal Overview</html>';
let filter={enabled:'0',mode:'0',entries:[]};
let tokenSeq=0;
const server=net.createServer(sock=>{
  sock.setEncoding('utf8'); let buf='',myToken=null,authed=false;
  sock.on('data',async d=>{
    buf+=d;
    while(true){
      const headEnd=buf.indexOf('\r\n\r\n'); if(headEnd<0)break;
      const head=buf.slice(0,headEnd); const m=head.match(/Content-Length: (\d+)/i);
      const len=m?Number(m[1]):0;
      if(buf.length<headEnd+4+len)break;
      const body=buf.slice(headEnd+4,headEnd+4+len); buf=buf.slice(headEnd+4+len);
      const [method,path]=head.split('\r\n')[0].split(' ');
      const send=(code,txt,extra='')=>sock.write(`HTTP/1.1 ${code} OK\r\nContent-Type: text/html\r\nContent-Length: ${Buffer.byteLength(txt)}\r\n${extra}\r\n${txt}`);
      const params=new URLSearchParams(body);
      if(method==='GET'&&path==='/index.asp') send(200,authed?INDEX_PAGE:LOGIN_PAGE);
      else if(method==='POST'&&path==='/asp/GetRandCount.asp'){ myToken='a'.repeat(31)+(++tokenSeq); send(200,'\ufeff'+myToken); }
      else if(method==='POST'&&path==='/login.cgi'){
        const ok=params.get('x.X_HW_Token')===myToken&&params.get('UserName')==='user'&&
          Buffer.from(params.get('PassWord')||'','base64').toString()==='correct-horse'&&
          head.includes('Cookie: Cookie=body:Language:english:id=-1');
        myToken=null;
        if(ok){ authed=true; send(200,INDEX_PAGE,'Set-Cookie: Cookie=sid=deadbeefcafe:Language:english:id=1; path=/\r\n'); }
        else send(200,LOGIN_PAGE);
      }
      else if(method==='GET'&&path==='/html/bbsp/macfilter/macfilter.asp'){
        if(!authed){send(200,LOGIN_PAGE);continue;}
        const entries=filter.entries.map((e,i)=>`stMacFilter("InternetGatewayDevice.X_HW_Security.MacFilter.${i+1}","${e}","")`).join(',');
        send(200,`<script>var enableFilter = '${filter.enabled}';var Mode = '${filter.mode}';var list=new Array(${entries});</script><input id="hwonttoken" value="${'b'.repeat(40)}">`);
      }
      else if(method==='POST'&&path.startsWith('/html/bbsp/macfilter/add.cgi')){
        if(authed&&params.get('x.X_HW_Token')==='b'.repeat(40))filter.entries.push(params.get('x.SourceMACAddress'));
        send(200,'ok');
      }
      else if(method==='POST'&&path.startsWith('/html/bbsp/macfilter/set.cgi')){
        if(authed){filter.enabled=params.get('x.MacFilterRight');filter.mode=params.get('x.MacFilterPolicy');}
        send(200,'ok');
      }
      else if(method==='POST'&&path.startsWith('/html/bbsp/macfilter/del.cgi')){
        const domain=[...params.keys()].find(k=>k.startsWith('InternetGatewayDevice'));
        const i=Number((domain||'').split('.').pop())-1;
        if(authed&&i>=0)filter.entries.splice(i,1);
        send(200,'ok');
      }
      else if(method==='POST'&&path.startsWith('/logout.cgi')){ authed=false; send(200,'bye'); }
      else send(404,'not found');
    }
  });
});
// Minimal raw client on ONE socket, mirroring home-agent-11.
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
  const login=await c.req('POST','/login.cgi',form,'Cookie=body:Language:english:id=-1');
  const sid=(login.head.match(/sid=([^;:]+)/)||[])[1];
  const idx=await c.req('GET','/index.asp','',sid?`Cookie=sid=${sid}:Language:english:id=1`:'');
  return{c,sid,idx};
}
(async()=>{
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  const port=server.address().port;
  // Wrong password: login page again, no session -> rejected, nothing saved.
  let a=await loginAttempt(port,'user','wrong');
  assert(!a.sid&&a.idx.body.includes('txt_Username'),'wrong password rejected');
  a.c.close();
  // Correct password on same connection: sid + authenticated index re-read.
  a=await loginAttempt(port,'user','correct-horse');
  assert(a.sid&&a.idx.body.includes('Logout')&&a.idx.body.includes('Network connection status: normal'),'correct login verified');
  const cookie=`Cookie=sid=${a.sid}:Language:english:id=1`;
  const mac='AA:BB:CC:DD:EE:FF';
  let page=await a.c.req('GET','/html/bbsp/macfilter/macfilter.asp','',cookie);
  assert(page.body.includes("var enableFilter = '0'")&&page.body.includes("var Mode = '0'"),'filter state parsed');
  const token='b'.repeat(40);
  await a.c.req('POST','/html/bbsp/macfilter/add.cgi?x=InternetGatewayDevice.X_HW_Security.MacFilter&RequestFile=html/bbsp/macfilter/macfilter.asp',
    new URLSearchParams({'x.SourceMACAddress':mac,'x.DeviceAlias':'','x.X_HW_Token':token}).toString(),cookie);
  await a.c.req('POST','/html/bbsp/macfilter/set.cgi?x=InternetGatewayDevice.X_HW_Security&RequestFile=html/bbsp/macfilter/macfilter.asp',
    new URLSearchParams({'x.MacFilterRight':'1','x.MacFilterPolicy':'0','x.X_HW_Token':token}).toString(),cookie);
  page=await a.c.req('GET','/html/bbsp/macfilter/macfilter.asp','',cookie);
  assert(page.body.includes("var enableFilter = '1'")&&page.body.includes(mac),'block verified by re-read');
  await a.c.req('POST','/html/bbsp/macfilter/del.cgi?x=InternetGatewayDevice.X_HW_Security.MacFilter&RequestFile=html/bbsp/macfilter/macfilter.asp',
    'InternetGatewayDevice.X_HW_Security.MacFilter.1=&x.X_HW_Token='+token,cookie);
  page=await a.c.req('GET','/html/bbsp/macfilter/macfilter.asp','',cookie);
  assert(!page.body.includes(mac),'unblock verified by re-read');
  a.c.close(); server.close();
  // Unreachable modem: connection refused is its own kind, never "wrong password".
  await assert.rejects(rawClient(port),'unreachable fixture refuses');
  console.log('1.19.22 OptiXstar LG8245X6-10 fixture OK');
})().catch(e=>{console.error(e);process.exit(1);});
