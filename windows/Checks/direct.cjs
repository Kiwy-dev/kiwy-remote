// Offline Chromium integration. Both WebView bridges use the actual embedded assets.
// Only synthetic file bytes and generated canvas frames. No STUN, desktop or OS input.
const { chromium }=require(process.env.PLAYWRIGHT_PATH || 'playwright');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const crypto=require('node:crypto');
const zlib=require('node:zlib');
const hash=text=>crypto.createHash('sha256').update(text).digest('hex');
const origin='https://kiwy-direct.invalid/';
const asset=ext=>fs.readFileSync(path.join(__dirname,'..','KiwyRemote','Direct.'+ext));
const {open:screen,post,event}=require('./assistance.cjs');

async function open(browser){
  const page=await browser.newPage();
  await page.route('**/*',route=>{
    const url=route.request().url();
    const headers={'Content-Security-Policy':"default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; media-src blob:; base-uri 'none'; frame-ancestors 'none'"};
    if(url===origin)return route.fulfill({contentType:'text/html',body:asset('html'),headers});
    if(url===origin+'session.js')return route.fulfill({contentType:'text/javascript',body:Buffer.concat([fs.readFileSync(path.join(__dirname,'../KiwyRemote/LocalCandidates.js')),Buffer.from('\n'),asset('js')]),headers});
    return route.abort();
  });
  await page.addInitScript(()=>{
    window.events=[];
    window.chrome.webview=new EventTarget();
    window.chrome.webview.postMessage=msg=>window.events.push(msg);
  });
  await page.goto(origin);await event(page,'loaded');
  return page;
}
const send=(page,packet)=>post(page,{type:'send',packet});
const read=async page=>(await event(page,'packet')).packet;
async function pair(browser){
  const a=await open(browser),b=await open(browser);
  await post(a,{type:'start',ice:[]});
  const {code:invite,expires}=await event(a,'code');
  assert.ok(invite.startsWith('K1O.'+expires+'.') && invite.length<=24576);
  const sdp=zlib.inflateRawSync(Buffer.from(invite.split('.').at(-1),'base64url')).toString();
  assert.match(sdp,/m=application /);assert.doesNotMatch(sdp,/m=(video|audio) /);
  await post(b,{type:'start',ice:[],code:' '+invite+'\n'});
  const {code:reply}=await event(b,'code');
  assert.ok(reply.startsWith('K1A.'+expires+'.'+hash(invite)+'.'));
  await post(a,{type:'answer',code:reply});
  const local=await event(a,'open'),remote=await event(b,'open');
  assert.equal(local.check,remote.check);assert.equal(local.check,hash(invite+'\n'+reply).slice(0,20).toUpperCase());
  await post(a,{type:'approve'});
  await b.waitForTimeout(120);
  for(const p of [a,b])assert.equal(await p.evaluate(()=>window.events.some(e=>e.type==='ready')),false);
  return {a,b};
}
async function run(browser){
  const {a,b}=await pair(browser);
  await post(b,{type:'approve'});
  for(const p of [a,b]){
    assert.equal((await event(p,'ready')).v,2);
    await p.evaluate(()=>{const time=Date.now();Date.now=()=>time+8*86400000;});
  }
  await a.waitForTimeout(650); // Simulate more than seven days after approval.
  for(const [from,to] of [[a,b],[b,a]]){
    const bytes=crypto.randomBytes(36879),id=crypto.randomBytes(16).toString('hex');
    const file={t:'file',v:2,name:'test.bin',size:bytes.length,id};
    await send(from,file);assert.deepEqual(await read(to),file);
    await send(to,{t:'accept',id});assert.deepEqual(await read(from),{t:'accept',id});
    for(let n=0;n<2;n++){
      const chunk={t:'chunk',id,n,data:bytes.subarray(n*36864,(n+1)*36864).toString('base64')};
      await send(from,chunk);assert.deepEqual(await read(to),chunk);
      await send(to,{t:'ack',id,n});assert.deepEqual(await read(from),{t:'ack',id,n});
    }
    await send(from,{t:'digest',id,sha:hash(bytes)});
    assert.deepEqual(await read(to),{t:'digest',id,sha:hash(bytes)});
    await send(to,{t:'saved',id});assert.deepEqual(await read(from),{t:'saved',id});
  }
  const host=await screen(browser,true,true),viewer=await screen(browser,false);
  await host.click('#share');await event(host,'selected');
  await post(host,{type:'start',control:true});
  await send(a,{t:'offer',platform:'windows',control:true,sdp:(await event(host,'signal')).sdp});
  await post(viewer,{type:'remote',sdp:(await read(b)).sdp});
  await send(b,{t:'answer',sdp:(await event(viewer,'signal')).sdp});
  await post(host,{type:'remote',sdp:(await read(a)).sdp});
  await event(host,'connected');await viewer.bringToFront();
  await viewer.waitForFunction(()=>window.events.some(e=>e.type==='video' && e.enabled),null,{timeout:15000});
  assert.equal(await viewer.evaluate(()=>window.events.some(e=>e.type==="preview")),false);
  await post(viewer,{type:'preview'});
  const thumb=Buffer.from((await event(viewer,'preview')).jpeg,'base64');
  assert.ok(thumb.length>64 && thumb.length<=49152 && thumb[0]===255 && thumb[1]===216);
  await viewer.mouse.click(500,300);
  await host.waitForFunction(()=>window.events.some(e=>e.packet && atob(e.packet).charCodeAt(0)===2));
  await post(host,{type:'revoke'});
  await viewer.waitForFunction(()=>window.events.some(e=>e.type==='video' && !e.enabled));
  await post(a,{type:'end'});await event(b,'end');
  await Promise.all([a,b,host,viewer].map(p=>p.close()));
  console.log('Direct codes, independent SHA, dual consent, long-lived session, v2 file frames, manual preview and separate assisted screen passed');
}
async function reject(browser){
  const {a,b}=await pair(browser);
  await send(a,{t:'file'});await event(a,'end');
  assert.equal(await b.evaluate(()=>window.events.some(e=>e.type==='packet')),false);
  await Promise.all([a.close(),b.close()]);
  const offer=await open(browser);
  await post(offer,{type:'start',ice:[]});
  const {code,expires}=await event(offer,'code');
  const sdp=zlib.inflateRawSync(Buffer.from(code.split('.').at(-1),'base64url')).toString();
  const deflate=text=>zlib.deflateRawSync(text).toString('base64url');
  await post(offer,{type:'answer',code:['K1A',expires,'0'.repeat(64),deflate(sdp)].join('.')});
  await event(offer,'end');await offer.close();
  for(const bad of ['https://example.org',code.replace(String(expires),'1000000000'),
    ...[sdp+'m=audio 9 RTP/AVP 0\r\n',sdp+'\0',sdp+'a=candidate:1 1 udp 42 127.0.0.1 9999 typ relay\r\n',
        sdp.replace('sha-256','sha-1'),sdp+'x'.repeat(32768)].map(t=>'K1O.'+expires+'.'+deflate(t))]){
    const p=await open(browser);
    await post(p,{type:'start',ice:[],code:bad});await event(p,'end');
    assert.equal(await p.evaluate(()=>window.events.some(e=>e.type==='code')),false);await p.close();
  }
  console.log('Rejected unapproved file, foreign reply, non-code, expired, media/relay, NUL, bad fingerprint and oversized SDP');
}
(async()=>{
  const browser=await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_PATH});
  try{await run(browser);await reject(browser);}finally{await browser.close();}
})().catch(e=>{console.error(e.name,e.stack?.split('\n').filter(l=>l.includes('.cjs')).join('\n'));process.exitCode=1;});
