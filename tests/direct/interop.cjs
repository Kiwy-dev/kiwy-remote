// Optional local cross-engine test. The test harness carries only the two
// manual codes between isolated processes. No relay, camera or input service.
'use strict';
const {chromium} = require(process.env.PLAYWRIGHT_PATH || 'playwright');
const {spawn} = require('node:child_process');
const {createInterface} = require('node:readline');
const {inflateRawSync} = require('node:zlib');
const {createHash} = require('node:crypto');
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const assert = require('node:assert/strict');
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
const now = () => Math.floor(Date.now()/1000);
const codePattern = /^[A-Za-z0-9_-]+$/;
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

function checkCodes(invite, reply) {
  const [a,expires,first] = invite.split('.');
  const [b,deadline,binding,second] = reply.split('.');
  assert(a==='K1O' && b==='K1A' && binding===hash(invite));
  assert(deadline===expires && Number(deadline)>now() && Number(deadline)<=now()+360);
  for (const payload of [first,second]) {
    assert(codePattern.test(payload) && payload.length<24576);
    const sdp=inflateRawSync(Buffer.from(payload,'base64url'),{maxOutputLength:32768}).toString();
    assert(sdp.startsWith('v=0') && sdp.includes('a=candidate:') && sdp.includes('a=fingerprint:sha-256'));
    assert(sdp.match(/^m=/gm)?.length===1 && /^m=application \d+ UDP\/DTLS\/SCTP webrtc-datachannel\r?$/m.test(sdp));
    assert(!/ typ relay\b/.test(sdp));
  }
  return hash(invite+'\n'+reply).slice(0,20).toUpperCase();
}

function nativePeer(executable) {
  const child=spawn(executable,[],{stdio:['pipe','pipe','ignore']});
  const queue=[];
  let closed=false;
  child.on('exit',()=>{closed=true;});
  child.stdin.on('error',()=>{closed=true;});
  createInterface({input:child.stdout}).on('line',line=>{
    try { const value=JSON.parse(line); if(value.event) queue.push(value); } catch { /* diagnostics */ }
  });
  return {
    send(cmd,extra={}) { child.stdin.write(JSON.stringify({cmd,...extra})+'\n'); },
    saw(event) { return queue.some(e=>e.event===event); },
    async wait(event) {
      const end=Date.now()+25000;
      while (Date.now()<end) {
        const i=queue.findIndex(e=>e.event===event);
        if(i>=0)return queue.splice(i,1)[0];
        if (closed || queue.some(e=>e.event==='error')) break;
        await pause(12);
      }
      throw Error('Native fixture waiting for '+event+', observed '+queue.map(e=>e.event).join(','));
    },
    async close() {
      if(!closed) this.send('close');
      await pause(250);
      if(!closed)child.kill();
    }
  };
}

async function runtime(browser,engine='Direct') {
  const page=await browser.newPage();
  const origin='https://kiwy-integration.invalid/';
  const asset=ext=>readFileSync(join(__dirname,'../../windows/KiwyRemote',engine+'.'+ext));
  const events=[];
  await page.exposeFunction('reportTestEvent',msg=>{events.push(msg);});
  await page.route('**/*',route=>{
    const url=route.request().url();
    if (url===origin) return route.fulfill({contentType:'text/html',body:asset('html')});
    if (url.startsWith(origin) && url.endsWith('.js')) return route.fulfill({contentType:'text/javascript',body:Buffer.concat([readFileSync(join(__dirname,'../../windows/KiwyRemote/LocalCandidates.js')),Buffer.from('\n'),asset('js')])});
    return route.abort();
  });
  await page.addInitScript(()=>{
    window.chrome.webview=new EventTarget();
    window.chrome.webview.postMessage=msg=>window.reportTestEvent(msg);
    window.RTCPeerConnection=class extends RTCPeerConnection {
      constructor(...args){super(...args);window.localTestPC=this;}
    };
    navigator.mediaDevices.getDisplayMedia=async()=>{
      const canvas=document.createElement('canvas');
      canvas.width=320;canvas.height=180;
      const ctx=canvas.getContext('2d');
      let n=0;
      setInterval(()=>{
        ctx.fillStyle=n++%2?'lime':'black';ctx.fillRect(0,0,320,180);
      },100);
      return canvas.captureStream(10);
    };
  });
  await page.goto(origin);
  const bridge={
    page,
    post(type,fields={}) {
      return page.evaluate(data=>window.chrome.webview.dispatchEvent(new MessageEvent('message',{data})),{type,...fields});
    },
    packet(packet) {return this.post('send',{packet});},
    async wait(type,pred=()=>true) {
      const end=Date.now()+25000;
      while (Date.now()<end) {
        const i=events.findIndex(e=>e.type===type && pred(e));
        if (i>=0) return events.splice(i,1)[0];
        if (events.some(e=>e.type==='end')) break;
        await pause(10);
      }
      throw Error('Browser waiting for '+type+', observed '+events.map(e=>e.type).join(','));
    },
    async read(t) {return (await this.wait('packet',e=>e.packet?.t===t)).packet;},
    async checkTransport() {
      const report=await page.evaluate(async()=>{
        const stats=await window.localTestPC.getStats();
        const transport=[...stats.values()].find(r=>r.type==='transport' && r.selectedCandidatePairId);
        const pair=stats.get(transport?.selectedCandidatePairId);
        return {state:transport?.dtlsState, cipher:transport?.dtlsCipher,
          local:stats.get(pair?.localCandidateId)?.candidateType,remote:stats.get(pair?.remoteCandidateId)?.candidateType};
      });
      assert.equal(report.state,'connected');
      assert(report.cipher && report.local && report.remote && ![report.local,report.remote].includes('relay'));
      return report.cipher;
    },
    saw(type) { return events.some(e=>e.type===type); },
    async close(){await page.close();}
  };
  await bridge.wait('loaded');
  return bridge;
}

// Drive the actual .NET transfer code across the Windows browser bridge.
// This replaces only the WPF picker and the synthetic macOS capture source.
async function files(web,mac,size) {
  const dll=join(__dirname,'dotnet/bin/Release/net10.0/Files.dll');
  const client=spawn('dotnet',[dll],{stdio:['pipe','pipe','inherit']});
  const rows=createInterface({input:client.stdout})[Symbol.asyncIterator]();
  const event=async(action,params={})=>{
    client.stdin.write(JSON.stringify({action,...params})+'\n');
    const {value,done}=await rows.next();
    assert(!done);
    const state=JSON.parse(value);
    assert(!state.packets.some(p=>p.t==='cancel'));
    for(const packet of state.packets)await web.packet(packet);
    return state;
  };
  const take=async t=>event('take',{packet:await web.read(t)});
  try{
    const chunk=36864;
    mac.send('send',{size});
    const meta=await web.read('file');
    assert(meta.size===size && meta.v===2 && !meta.sha && /^[a-f0-9]{32}$/.test(meta.id));
    const pending=await event('take',{packet:meta});
    assert(pending.pending && pending.packets.length===0);
    await pause(80);
    assert(!web.saw('packet') && !mac.saw('sent'));
    await event('allow');
    for(let n=0; n*chunk<meta.size; ++n)assert((await take('chunk')).busy);
    const digest=await web.read('digest');
    const state=await event('take',{packet:digest});
    assert(!state.busy && state.sha===digest.sha && state.packets.some(p=>p.t==='saved'));
    const sent=await mac.wait('sent');
    assert(sent.sha===state.sha);
    const offer=(await event('source',{size})).packets[0];
    const receipt=await mac.wait('file');
    assert(!receipt.sha && !offer.sha && offer.v===2);
    assert(!web.saw('packet'));
    mac.send('accept');
    const head=await take('accept');
    assert(head.packets.length===Math.min(16,Math.ceil(size/chunk)));
    let last;
    for(let n=0;n*chunk<size;n++){
      last=await take('ack');
      assert(last.busy);
    }
    const proof=last.packets.find(p=>p.t==='digest');
    assert(proof && /^[a-f0-9]{64}$/.test(proof.sha));
    const saved=await mac.wait('saved');
    assert(saved.sha===proof.sha);
    assert(!(await take('saved')).busy);
  }finally{
    client.stdin.end();
    if(client.exitCode==null)await new Promise(resolve=>client.once('exit',resolve));
  }
}

async function screen(browser,web,mac,macFirst) {
  const media=await runtime(browser,'Assistance');
  try{
    await media.post('init',{host:!macFirst,control:true,ice:[]});
    if(macFirst){
      mac.send('screen',{control:true});
      const offer=await web.read('offer');
      assert(offer.control && offer.sdp.includes('m=video '));
      await media.post('remote',{sdp:offer.sdp});
      await web.packet({t:'answer',sdp:(await media.wait('signal')).sdp});
      await media.wait('video',e=>e.enabled);
      mac.send('revoke');
      await media.wait('video',e=>!e.enabled);
    }else{
      await media.page.click('#share');
      await media.wait('selected');
      await media.post('start',{control:true});
      const offer=await media.wait('signal');
      await web.packet({t:'offer',sdp:offer.sdp,control:true,platform:'windows'});
      const answer=await web.read('answer');
      await media.post('remote',{sdp:answer.sdp});
      await mac.wait('granted');
      await media.post('revoke');
      await mac.wait('revoked');
    }
    await media.checkTransport();
  }finally{await media.close();}
}

async function cross(browser,executable,macFirst) {
  const web=await runtime(browser),mac=nativePeer(executable);
  try{
    let offer,answer;
    if(macFirst){
      mac.send('invite');
      offer=(await mac.wait('invite')).code;
      await web.post('start',{ice:[],code:offer});
      answer=(await web.wait('code')).code;
      mac.send('apply',{code:answer});
    }else{
      await web.post('start',{ice:[]});
      offer=(await web.wait('code')).code;
      mac.send('join',{code:offer});
      answer=(await mac.wait('reply')).code;
      await web.post('answer',{code:answer});
    }
    const expected=checkCodes(offer,answer);
    const [a,b]=await Promise.all([web.wait('open'),mac.wait('open')]);
    assert(a.check===expected && b.check===expected);
    const cipher=await web.checkTransport();
    await web.post('approve');
    await pause(180);
    assert(!mac.saw('verified') && !web.saw('ready'));
    mac.send('confirm');
    const [,ready]=await Promise.all([mac.wait('verified'),web.wait('ready')]);
    assert(ready.v===2 && ready.expires===0);
    console.log('PASS',macFirst?'Mac → Chromium':'Chromium → Mac','· manual exchange, comparison, bilateral approval, '+cipher);
    await files(web,mac,macFirst?26*1024*1024+13:1048576);
    console.log('PASS · confirmed binary document round trips, 16-chunk window, SHA-256 and save acknowledgement');
    await screen(browser,web,mac,macFirst);
    console.log('PASS · synthetic video, local grant and revocation');
  }finally{
    await mac.close();await web.close();
  }
}

async function main(){
  if(!process.env.KIWY_DIRECT_FIXTURE)throw Error('Set KIWY_DIRECT_FIXTURE to the macOS synthetic peer.');
  const browser=await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_PATH});
  try{
    for(const macFirst of [true,false])await cross(browser,process.env.KIWY_DIRECT_FIXTURE,macFirst);
  }finally{await browser.close();}
}
module.exports={nativePeer,checkCodes,runtime};
if(require.main===module)main().catch(e=>{
  // Avoid printing SDP, clipboard data or codes on failure.
  console.error(e.name,e.message?.startsWith('Browser waiting')||e.message?.startsWith('Native fixture')?e.message:'',
      e.stack?.split('\n').filter(l=>l.includes('interop.cjs')).join('\n'));
  process.exitCode=1;
});
