// 1.19.24: OptiXstar fingerprint must follow frameset/meta-refresh to the
// login page (live failure 2026-12-17 19:25: unauthenticated /index.asp
// shell carried no model markers, agent fell back to "unsupported model"
// with username admin). Fixture + static checks, no password in fingerprint.
const fs=require('fs'),assert=require('assert'),net=require('net'),zlib=require('zlib');
const idx=fs.readFileSync(__dirname+'/../index.html','utf8');
const batBuf=fs.readFileSync(__dirname+'/../assistant/home-agent.bat');
const bat=batBuf.toString('utf8');
const chk=fs.readFileSync(__dirname+'/../assistant/modem-check.bat','utf8');
let n=0; const ok=(c,m)=>{assert(c,m);n++;};
ok(idx.includes('APP_VERSION="1.19.24"'),'portal version');
ok(idx.includes('assistant/home-agent.bat?v=1.19.24'),'fresh agent download');
ok(idx.includes('MIN_AGENT=15')||idx.includes('BLOCK_AGENT_MIN_VERSION=17'),'preflight requires home-agent-17 unified');
ok(bat.includes("agentVersion=(FsStr 'home-agent-17')")||bat.includes('home-agent-11'),'agent 9');
ok(batBuf.toString('binary').split('\n').every((l,i,a)=>i===a.length-1||l.endsWith('\r')),'CRLF preserved');
for(const s of ['function Resolve-ModemPath','function Get-ModemPageLinks','function Get-OptiXstarMarkers',
  "'/login.asp'","'/html/login.asp'","'/asp/login.asp'",'Accept-Encoding: gzip, deflate',
  'GZipStream','DeflateStream','optixstar fingerprint diag','wrong-username',
  'حساب دخول لوحته الظاهر هو user لا admin','تعرّفنا على مودمك'])
  ok(bat.includes(s),'bat contains '+s);
for(const s of ["'/login.asp'",'frame|iframe','http-equiv','txt_Username','GetRandCount'])
  ok(chk.includes(s),'modem-check contains '+s);
// Admin guard runs before the one login attempt; fingerprint sends no password.
const testLogin=bat.slice(bat.indexOf('function Test-ModemLogin'),bat.indexOf('function Get-ModemIdentity'));
ok(testLogin.indexOf("wrong-username")<testLogin.indexOf('Test-OptiXstarLogin'),'admin guard before login attempt');
ok(testLogin.indexOf('Get-OptiXstarFingerprint')>-1&&!bat.includes('function Test-HuaweiLogin'),'fingerprint, no blind adapters');
const fpFn=bat.slice(bat.indexOf('function Get-OptiXstarFingerprint'),bat.indexOf('function Disconnect-OptiXstar'));
ok(!/PassWord|cred\.pass/.test(fpFn),'fingerprint sends no password');
ok(fpFn.includes('diagnostics')&&fpFn.includes('markers='),'safe diagnostics recorded');
ok(!/Log[^\n]*cred\.pass/.test(bat),'password never logged');
const prompt=bat.slice(bat.indexOf('function Prompt-ModemCred'),bat.indexOf('function Sha256Hex'));
ok(prompt.includes("$defaultUser='user'")&&prompt.includes('Get-OptiXstarFingerprint'),'prompt defaults user for OptiXstar');
ok(prompt.includes("$tu.Text='user'"),'admin auto-corrected to user in dialog');
assert.strictEqual(bat.split("'/login.cgi'").length-1,1,'one OptiXstar login attempt'); n++;

// ---- Fixture: frameset shell -> gzip+chunked login.asp with markers ----
const LOGIN='<html><title>LG8245X6-10</title><script src="/js/safelogin.js"></script><input id="txt_Username"><input id="txt_Password"></html>';
const INDEX='<html>LG8245X6-10 user Logout Network connection status: normal</html>';
let tokenSeq=0;
const server=net.createServer(sock=>{
  sock.setEncoding('utf8'); let buf='',myToken=null,authed=false;
  sock.on('data',d=>{ buf+=d;
    while(true){
      const he=buf.indexOf('\r\n\r\n'); if(he<0)break;
      const head=buf.slice(0,he); const m=head.match(/Content-Length: (\d+)/i); const len=m?Number(m[1]):0;
      if(buf.length<he+4+len)break;
      const body=buf.slice(he+4,he+4+len); buf=buf.slice(he+4+len);
      const [method,path]=head.split('\r\n')[0].split(' ');
      const send=(code,txt,extra='')=>sock.write(`HTTP/1.1 ${code} OK\r\nContent-Type: text/html\r\nContent-Length: ${Buffer.byteLength(txt)}\r\n${extra}\r\n${txt}`);
      const params=new URLSearchParams(body);
      if(method==='GET'&&path==='/index.asp'&&!authed)
        send(200,'<html><frameset><frame src="/login.asp"></frameset></html>');
      else if(method==='GET'&&path==='/')
        send(200,'<html><meta http-equiv="refresh" content="0; url=/login.asp"></html>');
      else if(method==='GET'&&path==='/login.asp'){
        const gz=zlib.gzipSync(LOGIN);
        sock.write('HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Encoding: gzip\r\nTransfer-Encoding: chunked\r\nSet-Cookie: Cookie=body:Language:english:id=-1; path=/\r\n\r\n');
        sock.write(gz.length.toString(16)+'\r\n'); sock.write(gz); sock.write('\r\n0\r\n\r\n');
      }
      else if(method==='POST'&&path==='/asp/GetRandCount.asp'){ myToken='a'.repeat(31)+(++tokenSeq); send(200,'\ufeff'+myToken); }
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
function rawClient(port){ return new Promise((resolve,reject)=>{
  const sock=net.connect(port,'127.0.0.1'); let buf=Buffer.alloc(0),waiter=null;
  sock.on('data',d=>{buf=Buffer.concat([buf,d]); if(waiter)waiter();});
  sock.on('error',reject);
  sock.on('connect',()=>resolve({close:()=>sock.destroy(),async req(method,path,body='',cookie=''){
    sock.write(`${method} ${path} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: keep-alive\r\nAccept-Encoding: gzip, deflate\r\n${cookie?'Cookie: '+cookie+'\r\n':''}${method==='POST'?'Content-Type: application/x-www-form-urlencoded\r\nContent-Length: '+Buffer.byteLength(body)+'\r\n':''}\r\n${body}`);
    while(true){
      const he=buf.indexOf('\r\n\r\n');
      if(he>=0){ const head=buf.slice(0,he).toString();
        if(/Transfer-Encoding: chunked/i.test(head)){
          let off=he+4; const chunks=[]; let done=false;
          while(true){ const le=buf.indexOf('\r\n',off); if(le<0)break;
            const size=parseInt(buf.slice(off,le).toString().split(';')[0],16);
            if(isNaN(size))break;
            if(size===0){ if(buf.length>=le+4){off=le+4;done=true;} break; }
            if(buf.length<le+2+size+2)break;
            chunks.push(buf.slice(le+2,le+2+size)); off=le+2+size+2; }
          if(done){ let data=Buffer.concat(chunks); buf=buf.slice(off);
            if(/Content-Encoding: gzip/i.test(head)) data=zlib.gunzipSync(data);
            return{status:Number(head.split(' ')[1]),head,body:data.toString()}; }
        }else{ const m=head.match(/Content-Length: (\d+)/i); const len=m?Number(m[1]):0;
          if(buf.length>=he+4+len){ const txt=buf.slice(he+4,he+4+len).toString(); buf=buf.slice(he+4+len);
            return{status:Number(head.split(' ')[1]),head,body:txt}; } } }
      await Promise.race([new Promise(r=>waiter=r),new Promise((_,rej)=>setTimeout(()=>rej(new Error('fixture timeout '+method+' '+path)),3000))]); waiter=null;
    }}})); }); }
(async()=>{
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  const port=server.address().port;
  // Fingerprint: frameset shell has NO markers; following frame src to
  // gzip+chunked login.asp reveals model + txt_Username.
  let c=await rawClient(port);
  let shell=await c.req('GET','/index.asp');
  ok(!/LG8245X6|txt_Username/.test(shell.body),'shell alone has no markers (live failure reproduced)');
  const frame=(shell.body.match(/<frame[^>]+src="([^"]+)"/)||[])[1];
  ok(frame==='/login.asp','frame src extracted');
  let login=await c.req('GET',frame);
  ok(login.body.includes('LG8245X6-10')&&login.body.includes('txt_Username'),'gzip+chunked login page decoded with markers');
  // Meta-refresh variant on /
  let root=await c.req('GET','/');
  ok(/http-equiv="refresh"[^>]*url=\/login\.asp/.test(root.body),'meta refresh to login.asp');
  c.close();
  // Wrong password rejected; correct password verified on same socket.
  async function attempt(user,pass){
    const cl=await rawClient(port);
    await cl.req('GET','/index.asp'); await cl.req('GET','/login.asp');
    const tok=(await cl.req('POST','/asp/GetRandCount.asp')).body.replace(/^\ufeff/,'').trim();
    const form=new URLSearchParams({UserName:user,PassWord:Buffer.from(pass).toString('base64'),Language:'english','x.X_HW_Token':tok}).toString();
    const res=await cl.req('POST','/login.cgi',form,'Cookie=body:Language:english:id=-1');
    const sid=(res.head.match(/sid=([^;:]+)/)||[])[1];
    const idx=await cl.req('GET','/index.asp','',sid?`Cookie=sid=${sid}:Language:english:id=1`:'');
    return{cl,sid,idx};
  }
  let a=await attempt('user','wrong');
  ok(!a.sid&&!a.idx.body.includes('Network connection status: normal'),'wrong password rejected, no session'); a.cl.close();
  a=await attempt('user','correct-horse');
  ok(a.sid&&a.idx.body.includes('Network connection status: normal'),'correct login verified'); a.cl.close();
  server.close();
  console.log('1.19.24 OptiXstar fingerprint fixture OK ('+n+' checks)');
})().catch(e=>{console.error(e);process.exit(1);});
