// 1.19.24: live log 2026-12-17T19:49:17 (home-agent-11) - unauthenticated
// /index.asp answered 403 (602 bytes, no markers) and the modem closed
// the shared TCP connection; the next probe died on Write and the catch
// broke the loop before /login.asp was tried. home-agent-11: login paths
// first, fresh TCP session per probe path, continue past any single
// path error, keep only the strong-fingerprint session for login.
const fs=require('fs'),assert=require('assert'),net=require('net');
const idx=fs.readFileSync(__dirname+'/../index.html','utf8');
const batBuf=fs.readFileSync(__dirname+'/../assistant/home-agent.bat');
const bat=batBuf.toString('utf8');
const chk=fs.readFileSync(__dirname+'/../assistant/modem-check.bat','utf8');
let n=0; const ok=(c,m)=>{assert(c,m);n++;};
ok(idx.includes('APP_VERSION="1.19.24"'),'portal version');
ok(idx.includes('assistant/home-agent.bat?v=1.19.24'),'fresh agent download');
ok(idx.includes('MIN_AGENT=15')||idx.includes('BLOCK_AGENT_MIN_VERSION=17'),'preflight requires home-agent-17 unified');
ok(bat.includes("agentVersion=(FsStr 'home-agent-17')"),'agent 9 heartbeat');
ok(!bat.includes('home-agent-8'),'no agent 8 left in bat');
ok(batBuf.toString('binary').split('\n').every((l,i,a)=>i===a.length-1||l.endsWith('\r')),'CRLF preserved');
const fp=bat.slice(bat.indexOf('function Get-OptiXstarFingerprint'),bat.indexOf('function Disconnect-OptiXstar'));
ok(fp.includes("$queue=@('/login.asp','/html/login.asp','/asp/login.asp','/index.asp','/')"),'login paths probed before index');
ok(fp.indexOf('while($queue.Count')<fp.indexOf('$sess=New-RawHttpSession'),'fresh session created inside probe loop');
ok(!/\bbreak\b/.test(fp.slice(fp.indexOf('}catch{'))),'catch never breaks remaining probes');
ok(fp.includes('continue')&&fp.includes('refused')&&fp.includes('forbiddenCount'),'continue + refused tracking');
ok(!/PassWord|cred\.pass/.test(fp),'fingerprint sends no password');
const links=bat.slice(bat.indexOf('function Get-ModemPageLinks'),bat.indexOf('function Get-OptiXstarMarkers'));
ok(links.includes('<a[^>]+href'),'403 body anchor links inspected');
const tl=bat.slice(bat.indexOf('function Test-ModemLogin'),bat.indexOf('function Get-ModemIdentity'));
ok(tl.includes('$fp.refused')&&tl.includes('رفض صفحات التعرّف'),'explicit refused message');
ok(tl.indexOf('$fp.refused')>-1&&!bat.includes('function Test-HuaweiLogin'),'refused stops before blind adapters/password');
ok(!tl.slice(tl.indexOf('$fp.refused'),tl.indexOf('if($fp.isOptix)')).includes('أرسل اسم الطراز'),'refused never asks model name');
const idn=bat.slice(bat.indexOf('function Get-ModemIdentity'),bat.indexOf('# --- LG8245X6-10 Wi-Fi Filtering'));
ok(idn.includes("supportLevel='refused'"),'identity refused for auto support request');
ok(idx.includes("lvl==='refused'")&&idx.includes('المودم رفض صفحات التعرّف'),'portal classify refused -> support request');
ok(chk.includes("$queue=@('/login.asp','/html/login.asp','/asp/login.asp','/index.asp','/')"),'modem-check login paths first');
ok(chk.includes("$level='refused'")&&chk.includes('Exception.Response'),'modem-check captures 403 and refused level');
ok(!/Log[^\n]*cred\.pass/.test(bat),'password never logged');

// ---- Fixture modem reproducing the live log ----
const LOGIN='<html><title>LG8245X6-10</title><script src="/js/safelogin.js"></script><input id="txt_Username"><input id="txt_Password"></html>';
const INDEX='<html>LG8245X6-10 user Logout Network connection status: normal</html>';
const FORBIDDEN=('<html><head><title>403 Forbidden</title></head><body>Forbidden</body></html>').padEnd(602,' ');
assert.strictEqual(Buffer.byteLength(FORBIDDEN),602); n++;
let mode='log';
let tokenSeq=0;
const server=net.createServer(sock=>{
  sock.setEncoding('utf8'); let buf='',myToken=null,authed=false;
  sock.on('error',()=>{});
  sock.on('data',d=>{ buf+=d;
    while(true){
      const he=buf.indexOf('\r\n\r\n'); if(he<0)break;
      const head=buf.slice(0,he); const m=head.match(/Content-Length: (\d+)/i); const len=m?Number(m[1]):0;
      if(buf.length<he+4+len)break;
      const body=buf.slice(he+4,he+4+len); buf=buf.slice(he+4+len);
      const [method,path]=head.split('\r\n')[0].split(' ');
      const send=(code,txt,extra='')=>sock.write(`HTTP/1.1 ${code} X\r\nContent-Type: text/html; charset=UTF-8\r\nContent-Length: ${Buffer.byteLength(txt)}\r\n${extra}\r\n${txt}`);
      const forbidClose=()=>{ send(403,FORBIDDEN); sock.end(); };
      const params=new URLSearchParams(body);
      if(method==='GET'&&mode==='refused') forbidClose();
      else if(method==='GET'&&path==='/index.asp'&&!authed) forbidClose();
      else if(method==='GET'&&path==='/login.asp'&&mode==='middle') forbidClose();
      else if(method==='GET'&&path==='/html/login.asp'&&mode==='middle') sock.destroy();
      else if(method==='GET'&&['/login.asp','/html/login.asp','/asp/login.asp'].includes(path)) send(200,LOGIN);
      else if(method==='POST'&&path==='/asp/GetRandCount.asp'){ myToken='b'.repeat(31)+(++tokenSeq); send(200,'\ufeff'+myToken); }
      else if(method==='POST'&&path==='/login.cgi'){
        const good=params.get('x.X_HW_Token')===myToken&&params.get('UserName')==='user'&&
          Buffer.from(params.get('PassWord')||'','base64').toString()==='correct-horse';
        myToken=null;
        if(good){ authed=true; send(200,INDEX,'Set-Cookie: Cookie=sid=deadbeefcafe:Language:english:id=1; path=/\r\n'); }
        else send(200,LOGIN);
      }
      else if(method==='GET'&&path==='/index.asp') send(200,INDEX);
      else send(404,'not found');
    }});
});
function probe(port,path){ return new Promise(resolve=>{
  const sock=net.connect(port,'127.0.0.1'); let buf=Buffer.alloc(0),done=false;
  const finish=v=>{if(!done){done=true;resolve(v);}};
  sock.on('error',e=>finish({path,error:e.message,sock}));
  sock.on('close',()=>{ if(!done)finish({path,error:'closed',sock}); });
  sock.on('data',d=>{ buf=Buffer.concat([buf,d]);
    const he=buf.indexOf('\r\n\r\n'); if(he<0)return;
    const head=buf.slice(0,he).toString(); const m=head.match(/Content-Length: (\d+)/i); const len=m?Number(m[1]):0;
    if(buf.length<he+4+len)return;
    finish({path,status:Number(head.split(' ')[1]),head,body:buf.slice(he+4,he+4+len).toString(),sock});
  });
  sock.on('connect',()=>sock.write(`GET ${path} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: keep-alive\r\n\r\n`));
  setTimeout(()=>finish({path,error:'timeout',sock}),3000);
});}
async function fingerprint(port){
  const queue=['/login.asp','/html/login.asp','/asp/login.asp','/index.asp','/'];
  const diag=[]; let forbidden=0,responses=0;
  for(const path of queue){
    const r=await probe(port,path);
    if(r.error){ diag.push(path+' error='+r.error); r.sock.destroy(); continue; }
    responses++; if(r.status===403)forbidden++;
    diag.push(path+' status='+r.status+' len='+Buffer.byteLength(r.body));
    if(/LG8245X6-10/.test(r.body)&&/txt_Username/.test(r.body))
      return{isOptix:true,model:'LG8245X6-10',sock:r.sock,diag,refused:false};
    r.sock.destroy();
  }
  return{isOptix:false,diag,refused:responses>0&&forbidden===responses};
}
function reqOn(sock,method,path,body='',cookie=''){ return new Promise((resolve,reject)=>{
  let buf=Buffer.alloc(0);
  const onData=d=>{ buf=Buffer.concat([buf,d]);
    const he=buf.indexOf('\r\n\r\n'); if(he<0)return;
    const head=buf.slice(0,he).toString(); const m=head.match(/Content-Length: (\d+)/i); const len=m?Number(m[1]):0;
    if(buf.length<he+4+len)return;
    sock.off('data',onData);
    resolve({status:Number(head.split(' ')[1]),head,body:buf.slice(he+4,he+4+len).toString()});
  };
  sock.on('data',onData); sock.on('error',reject);
  sock.write(`${method} ${path} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: keep-alive\r\n${cookie?'Cookie: '+cookie+'\r\n':''}${method==='POST'?'Content-Type: application/x-www-form-urlencoded\r\nContent-Length: '+Buffer.byteLength(body)+'\r\n':''}\r\n${body}`);
  setTimeout(()=>reject(new Error('timeout '+method+' '+path)),3000);
});}
(async()=>{
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  const port=server.address().port;
  mode='log';
  let direct=await probe(port,'/index.asp');
  ok(direct.status===403&&Buffer.byteLength(direct.body)===602&&!/LG8245X6|txt_Username/.test(direct.body),'live log reproduced: index 403, 602 bytes, no markers');
  direct.sock.destroy();
  let fp1=await fingerprint(port);
  ok(fp1.isOptix&&fp1.model==='LG8245X6-10','fresh connection reaches login.asp and identifies LG8245X6-10');
  async function attempt(sock,pass){
    const tok=(await reqOn(sock,'POST','/asp/GetRandCount.asp')).body.replace(/^\ufeff/,'').trim();
    const form=new URLSearchParams({UserName:'user',PassWord:Buffer.from(pass).toString('base64'),Language:'english','x.X_HW_Token':tok}).toString();
    const res=await reqOn(sock,'POST','/login.cgi',form,'Cookie=body:Language:english:id=-1');
    const sid=(res.head.match(/sid=([^;:]+)/)||[])[1];
    const idxr=await reqOn(sock,'GET','/index.asp','',sid?`Cookie=sid=${sid}:Language:english:id=1`:'');
    return{sid,idxr};
  }
  let a=await attempt(fp1.sock,'wrong');
  ok(!a.sid&&a.idxr.status===403,'wrong password rejected, no session'); fp1.sock.destroy();
  let fp2=await fingerprint(port);
  a=await attempt(fp2.sock,'correct-horse');
  ok(a.sid&&a.idxr.body.includes('Network connection status: normal'),'correct password verified on kept session'); fp2.sock.destroy();
  mode='middle';
  let fp3=await fingerprint(port);
  ok(fp3.isOptix&&fp3.diag.some(d=>d.startsWith('/html/login.asp error'))&&fp3.diag.some(d=>d.startsWith('/asp/login.asp status=200')),'middle failure does not stop remaining paths');
  fp3.sock.destroy();
  mode='refused';
  let fp4=await fingerprint(port);
  ok(!fp4.isOptix&&fp4.refused&&fp4.diag.filter(d=>d.includes('status=403')).length===5,'all 403 -> refused state, all 5 paths tried');
  server.close();
  console.log('1.19.24 OptiXstar 403 fresh-session fixture OK ('+n+' checks)');
})().catch(e=>{console.error(e);process.exit(1);});
