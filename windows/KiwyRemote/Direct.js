'use strict';
// Bundled, private WebView. No URL loads, file handles, screen or input access.
// WPF handles consent and storage. Only this data peer exchanges manual codes.
(() => {
  const bridge=window.chrome.webview, label='kiwy-direct-v1';
  const notify=(type,fields={})=>bridge.postMessage({type,...fields});
  const state=text=>document.getElementById('status').textContent='WebRTC · '+text;
  const utf8=new TextEncoder();
  const now=()=>Math.floor(Date.now()/1000);
  const ensure=ok=>{if(!ok)throw Error();};
  const hash=async text=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',utf8.encode(text))),
    b=>b.toString(16).padStart(2,'0')).join('');
  const encode=bytes=>btoa(String.fromCharCode(...bytes)).replaceAll('+','-').replaceAll('/','_').replace(/=+$/,'');
  let localIPv4;
  let pc,channel,invite,reply,expires=0,check,started=false,host=false,answering=false;
  let ended=false,opened=false,mine=false,theirs=false,ready=false,deadline=0;
  let v2=false;
  const timer=setInterval(()=>{if(expires && expired())end('expired');},500);
  // Only invitations expire. Consent remains revocable and disconnect ends the session.
  const expired=()=>!ready && (now()>=expires || performance.now()>=deadline);
  function filePolicy(packet){if(packet.t==='digest')ensure(v2);}
  function setExpiry(t) {
    const left=t-now();
    ensure(Number.isSafeInteger(t) && left>0 && left<=360);
    expires=t;deadline=performance.now()+left*1000;
  }
  function end(reason='network') {
    if(ended)return;
    ended=true;ready=false;clearInterval(timer);
    channel?.close();pc?.close();
    invite=reply=check=undefined;
    state('Conexión cerrada');notify('end',{reason});
  }
  async function transform(bytes,compress) {
    const stream=compress?new CompressionStream('deflate-raw'):new DecompressionStream('deflate-raw');
    const reader=new Blob([bytes]).stream().pipeThrough(stream).getReader();
    const output=new Uint8Array(32768);
    let length=0;
    try{
      for(;;) {
        const {done,value}=await reader.read();
        if(done)break;
        ensure(value.length+length<=output.length);
        output.set(value,length);length+=value.length;
      }
      ensure(length>0);
      return output.subarray(0,length);
    }finally{await reader.cancel().catch(()=>{});}
  }
  function validate(sdp) {
    ensure(utf8.encode(sdp).length<=32768 && !sdp.includes('\0') && !/\r(?!\n)/.test(sdp));
    const lines=sdp.split(/\r?\n/),media=lines.filter(l=>l.startsWith('m='));
    ensure(lines[0]==='v=0' && media.length===1 &&
      /^m=application [1-9][0-9]{0,4} UDP\/DTLS\/SCTP webrtc-datachannel$/.test(media[0]));
    const candidates=lines.filter(l=>l.startsWith('a=candidate:'));
    ensure(candidates.length && candidates.every(l=>/\styp\s+(host|srflx|prflx)(\s|$)/i.test(l)) &&
      !/\styp\s+relay\b/i.test(sdp));
    const fps=lines.filter(l=>l.startsWith('a=fingerprint:'));
    ensure(fps.length && fps.every(l=>/^a=fingerprint:sha-256 (?:[a-f0-9]{2}:){31}[a-f0-9]{2}$/i.test(l)));
    return sdp;
  }
  async function parse(code,offer) {
    ensure(typeof code==='string' && code.length<=24576);
    const parts=code.split('.');
    ensure(parts.length===(offer?3:4) && parts[0]===(offer?'K1O':'K1A') && /^\d{10}$/.test(parts[1]));
    if(offer)setExpiry(Number(parts[1]));
    else ensure(parts[1]===String(expires) && !expired() && parts[2]===await hash(invite));
    const payload=parts.at(-1);
    ensure(/^[a-zA-Z0-9_-]+$/.test(payload));
    const compressed=Uint8Array.from(atob(payload.replaceAll('-','+').replaceAll('_','/')),s=>s.charCodeAt(0));
    ensure(encode(compressed)===payload);
    const bytes=await transform(compressed,false);
    return validate(new TextDecoder('utf-8',{fatal:true,ignoreBOM:true}).decode(bytes));
  }
  async function exportLocal(description) {
    await pc.setLocalDescription(description);
    if(pc.iceGatheringState!=='complete')await new Promise((resolve,reject)=>{
      const timeout=setTimeout(()=>finish(false),18000);
      const changed=()=>{if(pc.iceGatheringState==='complete')finish(true);};
      function finish(ok){clearTimeout(timeout);pc.removeEventListener('icegatheringstatechange',changed);ok?resolve():reject(Error());}
      pc.addEventListener('icegatheringstatechange',changed);changed();
    });
    ensure(!ended && !expired());
    const payload=encode(await transform(utf8.encode(validate(kiwyLocalDescription(pc.localDescription.sdp,localIPv4))),true));
    const code=host?'K1O.'+expires+'.'+payload:'K1A.'+expires+'.'+await hash(invite)+'.'+payload;
    ensure(!ended && !expired() && code.length<=24576);
    if(host)invite=code;else reply=code;
    state(host?'Esperando respuesta':'Esperando que abran tu respuesta');
    notify('code',{code,expires});
  }
  function transmit(packet) {
    filePolicy(packet);
    const json=JSON.stringify(packet);
    ensure(!expired() && !ended && channel?.readyState==='open' && channel.bufferedAmount<=1048576 &&
      json.length<=65536 && utf8.encode(json).length<=65536);
    channel.send(json);
  }
  function tryReady() {
    if(!opened || !mine || !theirs || ready)return;
    ensure(!ended && !expired());
    ready=true;expires=0;deadline=0;clearInterval(timer);
    state('Conexión directa cifrada');notify('ready',{expires,v:v2?2:1});
  }
  function bind(dc) {
    if(ended || channel || dc.label!==label || !dc.ordered || dc.maxRetransmits!=null ||
        dc.maxPacketLifeTime!=null || dc.negotiated || dc.protocol) {
      dc.close();end('invalid');return;
    }
    channel=dc;
    dc.onclose=dc.onerror=()=>end();
    dc.onopen=async()=>{
      try{
        ensure(!ended && !expired() && invite && reply);
        check=(await hash(invite+'\n'+reply)).slice(0,20).toUpperCase();
        ensure(!ended && !expired());
        opened=true;state('Verifica ambos equipos');notify('open',{check});
      }catch{end('invalid');}
    };
    dc.onmessage=event=>{
      try{
        ensure(!ended && !expired() && typeof event.data==='string' &&
          event.data.length<=65536 && utf8.encode(event.data).length<=65536);
        const packet=JSON.parse(event.data);
        ensure(packet && typeof packet.t==='string');
        if(packet.t==='ok'){
          ensure(!theirs && (packet.v===undefined || packet.v===2));v2=packet.v===2;theirs=true;tryReady();return;
        }
        ensure(ready && ['file','accept','cancel','chunk','ack','digest','saved',host?'answer':'offer'].includes(packet.t));
        filePolicy(packet);notify('packet',{packet});
      }catch{end('invalid');}
    };
  }
  async function start(data) {
    ensure(!started);started=true;
    host=data.code==null;
    localIPv4=data.localIPv4;
    ensure(Array.isArray(data.ice) && data.ice.length<=1 &&
      data.ice.every(s=>s.urls==='stun:stun.cloudflare.com:3478'));
    const remote=host?null:await parse(invite=data.code.trim(),true);
    if(host)setExpiry(now()+300);
    ensure(!ended);
    pc=new RTCPeerConnection({iceServers:data.ice.map(({urls})=>({urls})),bundlePolicy:'max-bundle'});
    pc.ontrack=()=>end('invalid');
    pc.onconnectionstatechange=()=>{if(['failed','disconnected','closed'].includes(pc.connectionState))end();};
    pc.ondatachannel=e=>bind(e.channel);
    if(host){
      bind(pc.createDataChannel(label,{ordered:true}));
      await exportLocal(await pc.createOffer());
    }else{
      await pc.setRemoteDescription({type:'offer',sdp:remote});
      await exportLocal(await pc.createAnswer());
    }
  }
  bridge.addEventListener('message',async ({data})=>{
    if(ended)return;
    try{
      switch(data.type) {
        case 'start':await start(data);break;
        case 'answer': {
          ensure(host && invite && !answering && !expired());answering=true;
          reply=data.code.trim();
          const sdp=await parse(reply,false);
          ensure(!ended && !expired());
          await pc.setRemoteDescription({type:'answer',sdp});break;
        }
        case 'approve':
          ensure(opened && !mine && !expired());
          transmit({t:'ok',v:2});mine=true;tryReady();break;
        case 'send':
          ensure(ready && ['file','accept','cancel','chunk','ack','digest','saved',host?'offer':'answer'].includes(data.packet?.t));
          transmit(data.packet);break;
        case 'end':end('closed');break;
        default:throw Error();
      }
    }catch{end('invalid');}
  });
  window.addEventListener('pagehide',()=>end('closed'));
  notify('loaded');
})();
