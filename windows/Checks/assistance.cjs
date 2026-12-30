// Optional integration test: Playwright Chromium, generated canvas, no screen or OS input.
// Requires a preinstalled Playwright. No remote site or real credential is used.
const { chromium } = require(process.env.PLAYWRIGHT_PATH || 'playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const origin='https://kiwy-assistance.invalid/';
const asset = name => fs.readFileSync(path.join(__dirname,'..','KiwyRemote','Assistance.'+name));
const headers={'Content-Security-Policy':"default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; media-src blob:; base-uri 'none'; frame-ancestors 'none'"};
async function open(browser,host,monitor=false,jitterMode='default'){
  const page=await browser.newPage();
  await page.route('**/*',route=>{
    const url=route.request().url();
    if(url===origin)return route.fulfill({contentType:'text/html',body:asset('html'),headers});
    if(url===origin+'session.js')return route.fulfill({contentType:'text/javascript',body:Buffer.concat([fs.readFileSync(path.join(__dirname,'../KiwyRemote/LocalCandidates.js')),Buffer.from('\n'),asset('js')]),headers});
    return route.abort();
  });
  await page.addInitScript(({monitor,jitterMode})=>{
    window.events=[];
    window.displayConstraints=[];
    window.jitterTargets=[];
    window.jitterRejections=0;
    window.receivers=[];
    window.chrome.webview=new EventTarget();
    window.chrome.webview.postMessage=msg=>window.events.push(msg);
    if(jitterMode==='supported'){
      const desc=Object.getOwnPropertyDescriptor(RTCRtpReceiver.prototype,'jitterBufferTarget');
      if(!desc || desc.configurable){
        Object.defineProperty(RTCRtpReceiver.prototype,'jitterBufferTarget',{
          configurable:true,
          get(){return desc?.get?desc.get.call(this):this.__kiwyJitter??null;},
          set(value){
            window.jitterTargets.push(value);
            if(desc?.set)desc.set.call(this,value);
            else this.__kiwyJitter=value;
          }
        });
      }
    }else if(jitterMode==='absent'){
      delete RTCRtpReceiver.prototype.jitterBufferTarget;
      const NativePC=window.RTCPeerConnection;
      window.RTCPeerConnection=function(...args){
        const instance=new NativePC(...args);
        instance.addEventListener('track',ev=>window.receivers.push(ev.receiver));
        return instance;
      };
      window.RTCPeerConnection.prototype=NativePC.prototype;
    }else if(jitterMode==='reject'){
      Object.defineProperty(RTCRtpReceiver.prototype,'jitterBufferTarget',{
        configurable:true,
        get(){return null;},
        set(){
          window.jitterRejections++;
          throw new DOMException('jitterBufferTarget rejected','InvalidStateError');
        }
      });
    }
    navigator.mediaDevices.getDisplayMedia=async constraints=>{
      window.displayConstraints.push(constraints);
      const canvas=document.createElement('canvas');
      canvas.width=320;canvas.height=180;
      let frame=0;
      const paint=()=>{
        const ctx=canvas.getContext('2d');
        ctx.fillStyle='black';ctx.fillRect(0,0,320,180);
        ctx.fillStyle='white';ctx.fillText('Test '+frame++,45,60);
      };
      paint();window.draw=setInterval(paint,100);
      const stream=canvas.captureStream(10),track=stream.getVideoTracks()[0];
      const read=track.getSettings.bind(track);
      track.getSettings=()=>({...read(),displaySurface:monitor?'monitor':'window'});
      return stream;
    };
  },{monitor,jitterMode});
  await page.goto(origin);
  await event(page,'loaded');
  await post(page,{type:'init',host,ice:[],control:true});
  return page;
}
const post=(page,data)=>page.evaluate(data=>window.chrome.webview.dispatchEvent(new MessageEvent('message',{data})),data);
async function event(page,type){
  await page.waitForFunction(t=>window.events.some(e=>e.type===t),type,{timeout:16000});
  return page.evaluate(t=>window.events.splice(window.events.findIndex(e=>e.type===t),1)[0],type);
}
async function run(browser,grant,jitterMode='supported'){
  const a=await open(browser,true,grant),b=await open(browser,false,false,jitterMode);
  try{
    await a.click('#share');
    const selected=await event(a,'selected');
    const constraints=await a.evaluate(()=>window.displayConstraints);
    assert.equal(constraints.length,1);
    assert.deepEqual(constraints[0],{video:{frameRate:{ideal:60}},audio:false});
    assert.equal(selected.monitor,grant);
    // Simulated native consent: the real WPF owner additionally verifies a single monitor.
    await post(a,{type:'start',control:grant});
    const offer=await event(a,'signal');
    assert.match(offer.sdp,/m=video /);
    assert.equal(offer.sdp.includes('m=application '),grant);
    await post(b,{type:'remote',sdp:offer.sdp});
    const answer=await event(b,'signal');
    await post(a,{type:'remote',sdp:answer.sdp});
    await event(a,'connected');
    await b.waitForFunction(expected=>window.events.some(e=>e.type==='video' && e.enabled===expected),grant,{timeout:15000});
    if(jitterMode==='supported')assert.deepEqual(await b.evaluate(()=>window.jitterTargets),[0]);
    else if(jitterMode==='absent')assert.deepEqual(await b.evaluate(()=>window.receivers.map(r=>({has:'jitterBufferTarget' in r,own:Object.prototype.hasOwnProperty.call(r,'jitterBufferTarget')}))),[{has:false,own:false}]);
    else if(jitterMode==='reject')assert.equal(await b.evaluate(()=>window.jitterRejections),1);
    await b.bringToFront();
    await b.mouse.click(500,300);
    if(grant){
      await a.waitForFunction(()=>window.events.some(e=>e.packet && atob(e.packet).charCodeAt(0)===2));
      await b.keyboard.press('KeyA');
      await a.waitForFunction(()=>window.events.some(e=>e.packet && atob(e.packet).charCodeAt(0)===5));
      await b.keyboard.press('F8');
      await event(b,'focus');
      await a.waitForFunction(()=>window.events.some(e=>e.text && JSON.parse(e.text).type==='release'));
      await b.evaluate(()=>window.events.length=0);
      await post(a,{type:'revoke'});
      assert.equal((await event(b,'video')).enabled,false);
    }
    await a.evaluate(()=>window.events.length=0);
    await b.mouse.click(580,320);
    await b.waitForTimeout(120);
    assert.equal(await a.evaluate(()=>window.events.some(e=>e.packet)),false);
    await post(a,{type:'end'});await event(a,'end');
    console.log('Synthetic WebRTC screen passed: '+(grant?'input, F8 release, revoke':'view only')+' (jitterBufferTarget: '+jitterMode+')');
  }finally{await Promise.all([a.close(),b.close()]);}
}
module.exports={open,post,event};
if(require.main===module)(async()=>{
  const browser=await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_PATH});
  try{
    await run(browser,false,'supported');
    await run(browser,true,'supported');
    await run(browser,false,'absent');
    await run(browser,false,'reject');
  }finally{await browser.close();}
})().catch(e=>{console.error(e.name, e.stack?.split('\n').filter(l=>l.includes('assistance.cjs')).join('\n'));process.exitCode=1;});
