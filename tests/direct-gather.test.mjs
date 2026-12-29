import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {getEventListeners} from 'node:events';
import vm from 'node:vm';

const source=name=>readFileSync(new URL('../windows/KiwyRemote/'+name+'.js',import.meta.url),'utf8');
const common=source('LocalCandidates');
const host='a=candidate:1 1 udp 1234 phone.local 4000 typ host\r\n';
const internet='a=candidate:2 1 UDP 2345 192.0.2.8 45678 typ srflx raddr 0.0.0.0 rport 0\r\n';
const relay=internet.replace('srflx','relay');

// Emit the same candidate/state events as WebView2, with no real STUN or wait.
function fixture(sdp,state='gathering'){
  const pc=new EventTarget(), controller=new AbortController(), timers=new Map();
  pc.localDescription={sdp};pc.iceGatheringState=state;
  let now=0;
  const context=vm.createContext({
    URL,AbortController,performance:{now:()=>now},
    setTimeout(fn,ms){timers.set(fn,now+ms);return fn;},
    clearTimeout:fn=>timers.delete(fn)
  });
  vm.runInContext(common,context);
  return {
    pc,context,
    gather:()=>context.kiwyGatherLocal(pc,controller.signal,true,18000),
    cancel:()=>controller.abort(),
    candidate(line){pc.localDescription.sdp+=line;pc.dispatchEvent(new Event('icecandidate'));},
    tick(ms){
      const end=now+ms;
      while(timers.size){
        const [fn,time]=[...timers].sort((a,b)=>a[1]-b[1])[0];
        if(time>end)break;
        timers.delete(fn);now=time;fn();
      }
      now=end;
    },
    pending(){assert.equal(timers.size,1);},
    clean(){
      assert.equal(timers.size,0);
      assert.equal(getEventListeners(controller.signal,'abort').length,0);
      for(const event of ['icecandidate','icegatheringstatechange'])
        assert.equal(getEventListeners(pc,event).length,0);
    }
  };
}

test('WebView direct takes a complete SDP immediately, including completion during grace',async()=>{
  for(const state of ['complete','gathering']){
    const f=fixture(host,state), result=f.gather();
    if(state!=='complete'){
      f.pc.iceGatheringState='complete';
      f.pc.dispatchEvent(new Event('icegatheringstatechange'));
    }
    assert.equal(await result,host);f.clean();
  }
});

test('WebView direct waits 500 ms for early STUN and 200 ms after late STUN',async()=>{
  for(const when of [0,1100]){
    const f=fixture(host),result=f.gather();
    f.tick(when);f.candidate(internet);
    f.tick(when?199:499);f.pending();
    const extra=host.replace('phone.local','second.local');
    f.candidate(extra);f.tick(1);
    assert.equal(await result,host+internet+extra);f.clean();
    f.candidate(relay);f.clean();
  }
});

test('WebView direct waits 5 s for LAN fallback, and never releases a stale public snapshot',async()=>{
  for(const lan of [host,host.replace('phone.local','192.168.1.10'),host.replace('phone.local','fd00::3')]){
    const f=fixture(lan+internet), result=f.gather();
    f.pc.localDescription.sdp=lan;
    f.tick(4999);f.pending();f.tick(1);
    assert.equal(await result,lan);f.clean();
  }
});

test('WebView direct rejects unusable snapshots, relay and cancelled gathering',async()=>{
  for(const sdp of ['',host.replace('udp','tcp'),host.replace('4000','70000'),
    host.replace('phone.local','127.0.0.1'),host.replace('phone.local','::'),
    internet.replace('192.0.2.8','phone.local'),internet.replace('192.0.2.8','10.0.1.5')]){
    const f=fixture(sdp), result=f.gather();
    f.tick(17999);f.pending();f.tick(1);
    await assert.rejects(result);f.clean();
  }
  const f=fixture(host), result=f.gather();
  f.candidate(relay);await assert.rejects(result);f.clean();
  for(const before of [false,true]){
    const pending=fixture(internet);
    if(before)pending.cancel();
    const result=pending.gather();
    pending.cancel();await assert.rejects(result);pending.clean();
  }
});

test('Closing the QR window during gathering never delivers a late code',async()=>{
  const f=fixture(host),events=[];
  let send;
  const webview={addEventListener(_,fn){send=data=>fn({data});},postMessage:e=>events.push(e)};
  Object.assign(f.context,{
    TextEncoder,setInterval(){},clearInterval(){},
    window:{chrome:{webview},addEventListener(){}},document:{getElementById:()=>({})},
    RTCPeerConnection:class {constructor(){return f.pc;}}
  });
  Object.assign(f.pc,{
    setLocalDescription(){},createOffer(){},close(){},
    createDataChannel(label,{ordered}){return {label,ordered,close(){}};}
  });
  vm.runInContext(source('Direct'),f.context);
  const pending=send({type:'start',ice:[]});
  await new Promise(r=>setImmediate(r));f.pending();
  await send({type:'end'});await pending;
  f.candidate(internet);f.tick(18000);f.clean();
  assert.deepEqual(events.map(e=>e.type),['loaded','end']);
  assert.equal(events.at(-1).reason,'closed');
});

test('Only direct video without TURN opts in. Server rooms retain the original wait',async()=>{
  for(const [direct,turn,stop] of [[true,false,false],[false,false,false],[false,true,false],[true,false,true]]){
    const f=fixture(internet),events=[];
    let send;
    const webview={addEventListener(_,fn){send=data=>fn({data});},postMessage:e=>events.push(e)};
    Object.assign(f.context,{
      window:{chrome:{webview},addEventListener(){}},document:{getElementById:()=>({})},
      RTCPeerConnection:class {constructor(){return f.pc;}}
    });
    Object.assign(f.pc,{getTransceivers:()=>[],setLocalDescription(){},createAnswer(){},setRemoteDescription(){},close(){}});
    vm.runInContext(source('Assistance'),f.context);
    const ice=[{urls:turn?'turn:example.invalid':'stun:stun.cloudflare.com:3478'}];
    await send({type:'init',host:false,direct,ice});
    const pending=send({type:'remote',sdp:'offer'});
    await new Promise(r=>setImmediate(r));f.pending();
    if(stop)await send({type:'end'});
    else{
      if(turn)f.candidate(relay);
      f.tick(direct?499:8999);f.pending();f.tick(1);
    }
    await pending;f.clean();
    assert.deepEqual(events.map(e=>e.type),['loaded',stop?'end':'signal']);
    if(!stop)assert.equal(events.at(-1).sdp,internet+(turn?relay:''));
  }
});
