'use strict';
// Embedded document. Network signalling and all consent decisions stay in WPF.
const stage=document.getElementById('screen'), choose=document.getElementById('share');
const message=document.getElementById('message');
const bridge=window.chrome.webview;
const notify=(type,fields={})=>bridge.postMessage({type,...fields});
let localIPv4;
const lifetime=new AbortController();
let direct=false;
let pc, channel, capture, host, authorized=false, controlCapable=false;
let remoteSet=false, stopped=false, firstFrame=false, seq=0, initializing=false;
const label='kiwy-input-v1';
function release(){
  if(!host && channel?.readyState==='open' && authorized)channel.send('{"type":"release"}');
}
function revoke(){
  release();authorized=false;
  if(host && channel?.readyState==='open')channel.send('{"type":"control","enabled":false}');
  channel?.close();
}
function end(){
  if(stopped)return;
  stopped=true;lifetime.abort();
  try{revoke();}catch{}
  capture?.getTracks().forEach(t=>t.stop());
  pc?.close();stage.srcObject=null;
  notify('end');
}
function status(){
  if(firstFrame && !host)notify('video',{enabled:authorized});
}
function bind(dc){
  if(channel || dc.label!==label || !dc.ordered || dc.maxRetransmits!=null || dc.maxPacketLifeTime!=null || !controlCapable){
    dc.close();return;
  }
  channel=dc;dc.binaryType='arraybuffer';
  dc.onopen=()=>{
    if(host && authorized)dc.send('{"type":"control","enabled":true}');
  };
  dc.onclose=()=>{authorized=false;if(host)notify('revoked');else status();};
  dc.onerror=()=>{authorized=false;dc.close();if(host)notify('revoked');else status();};
  dc.onmessage=e=>{
    if(stopped || dc.readyState!=='open')return;
    if(host){
      if(!authorized || !capture?.active || capture.getVideoTracks()[0]?.readyState!=='live')return;
      if(typeof e.data==='string' && e.data.length<=4096)notify('input',{text:e.data});
      else if(e.data instanceof ArrayBuffer && e.data.byteLength<=96)
        notify('input',{packet:btoa(String.fromCharCode(...new Uint8Array(e.data)))});
    }else if(typeof e.data==='string' && e.data.length<120){
      let info;try{info=JSON.parse(e.data);}catch{return;}
      if(info?.type==='control'){authorized=info.enabled===true;status();}
    }
  };
}
async function local(description){
  if(stopped)return;
  await pc.setLocalDescription(description);
  const sdp=await kiwyGatherLocal(pc,lifetime.signal,direct,9000);
  if(!stopped)notify('signal',{sdp:kiwyLocalDescription(sdp,localIPv4)});
}
choose.onclick=async e=>{
  if(!host || !e.isTrusted || initializing || stopped)return;
  initializing=true;choose.disabled=true;
  try{
    capture=await navigator.mediaDevices.getDisplayMedia({video:{frameRate:{ideal:60}},audio:false});
    if(stopped){capture.getTracks().forEach(t=>t.stop());return;}
    const track=capture.getVideoTracks()[0];
    if(!track || !capture.active)throw Error();
    track.onended=end;
    track.onmute=end;
    const detail=track.getSettings();
    // Do not keep control when the chosen surface changes after consent.
    const geometryWatch=setInterval(()=>{
      if(stopped){clearInterval(geometryWatch);return;}
      if(!authorized)return;
      const next=track.getSettings();
      if(next.displaySurface!=='monitor' || next.width!==detail.width || next.height!==detail.height){
        revoke();notify('revoked');
      }
    },500);
    choose.hidden=true;
    message.textContent='Fuente elegida. No hay acceso al teclado ni al ratón hasta que lo autorices.';
    notify('selected',{monitor:detail.displaySurface==='monitor',width:detail.width,height:detail.height});
  }catch{end();}
};
bridge.addEventListener('message',async e=>{
  const data=e.data;
  if(stopped)return;
  try{
    if(data.type==='init' && !pc){
      host=data.host;
      localIPv4=data.localIPv4;
      direct=data.direct===true && data.ice.every(s=>s.urls==='stun:stun.cloudflare.com:3478');
      controlCapable=data.control;
      pc=new RTCPeerConnection({iceServers:data.ice,bundlePolicy:'max-bundle'});
      pc.onconnectionstatechange=()=>{
        if(['failed','disconnected','closed'].includes(pc.connectionState))end();
        if(pc.connectionState==='connected')notify('connected');
      };
      if(host){
        message.textContent='Elige una ventana para solo mostrarla o una pantalla completa para permitir el control en una PC con un monitor.';
        choose.hidden=false;
      }else{
        pc.ondatachannel=e=>bind(e.channel);
        pc.ontrack=e=>{
          if(e.track.kind!=='video' || stage.srcObject)return;
          // Ask for the browser's minimum adaptive delay when WebView2 supports it.
          if(e.receiver && 'jitterBufferTarget' in e.receiver){
            try{e.receiver.jitterBufferTarget=0;}catch{}
          }
          e.track.onended=end;
          e.track.onmute=()=>{if(firstFrame)end();};
          stage.srcObject=new MediaStream([e.track]);
          stage.hidden=false;
          stage.requestVideoFrameCallback(()=>{
            if(stopped)return;
            firstFrame=true;status();
          });
          stage.play().catch(end);
        };
      }
    }else if(data.type==='start' && host && capture?.active){
      authorized=data.control && controlCapable;
      if(authorized)bind(pc.createDataChannel(label,{ordered:true}));
      pc.addTransceiver(capture.getVideoTracks()[0],{direction:'sendonly',streams:[capture]});
      message.textContent='Compartiendo esta fuente. Para salir, elige Terminar asistencia.';
      await local(await pc.createOffer());
    }else if(data.type==='remote' && !remoteSet){
      remoteSet=true;
      await pc.setRemoteDescription({type:host?'answer':'offer',sdp:data.sdp});
      if(!host){
        for(const t of pc.getTransceivers())t.direction=t.receiver.track.kind==='video'?'recvonly':'inactive';
        await local(await pc.createAnswer());
      }
    }else if(data.type==='revoke')revoke();
    else if(data.type==='end')end();
    else if(data.type==='focus' && !host)stage.focus();
    else if(data.type==='preview' && !host){
      let jpeg='';
      if(firstFrame && !document.hidden && stage.readyState>=2 && !stage.paused && stage.videoWidth && stage.videoHeight){
        const canvas=document.createElement('canvas');
        canvas.width=192;canvas.height=108;
        const ctx=canvas.getContext('2d',{alpha:false});
        const ratio=Math.min(192/stage.videoWidth,108/stage.videoHeight);
        const width=ratio*stage.videoWidth,height=ratio*stage.videoHeight;
        ctx.drawImage(stage,(192-width)/2,(108-height)/2,width,height);
        jpeg=canvas.toDataURL('image/jpeg',.7).split(',')[1];
      }
      notify('preview',{jpeg});
    }
  }catch{end();}
});
function canSend(){
  return !host && !stopped && firstFrame && authorized && channel?.readyState==='open' &&
    !document.hidden && stage.readyState>=2 && !stage.paused;
}
function send(buf){
  if(!canSend())return;
  if(channel.bufferedAmount>65536){end();return;}
  channel.send(buf);
}
function packet(e,tag,size){
  const data=new DataView(new ArrayBuffer(size));
  data.setUint8(0,tag);
  data.setUint8(1,e.shiftKey+2*e.ctrlKey+4*e.altKey+8*e.metaKey);
  return data;
}
function pointer(e,tag){
  if(!e.isTrusted || !canSend() || !e.isPrimary && tag!==4)return;
  const r=stage.getBoundingClientRect();
  const scale=Math.min(r.width/stage.videoWidth,r.height/stage.videoHeight);
  const w=scale*stage.videoWidth,h=scale*stage.videoHeight;
  const x=(e.clientX-r.left-(r.width-w)/2)/w,y=(e.clientY-r.top-(r.height-h)/2)/h;
  if(!Number.isFinite(x+y) || x<0 || x>1 || y<0 || y>1){if(tag===3)release();return;}
  if(tag===2){stage.focus();stage.setPointerCapture(e.pointerId);}
  e.preventDefault();
  const data=packet(e,tag,tag===1?10:tag===4?15:11);
  const offset=tag===1?2:3;
  if(tag!==1)data.setUint8(2,tag===4?3:e.button);
  data.setUint16(offset,Math.round(x*65535),true);
  data.setUint16(offset+2,Math.round(y*65535),true);
  if(tag===4){
    data.setFloat32(7,e.deltaX,true);data.setFloat32(11,e.deltaY,true);
  }else data.setUint32(offset+4,++seq,true);
  send(data.buffer);
}
stage.onpointermove=e=>pointer(e,1);stage.onpointerdown=e=>pointer(e,2);stage.onpointerup=e=>pointer(e,3);
stage.onpointercancel=release;
stage.onwheel=e=>pointer(e,4);stage.oncontextmenu=e=>e.preventDefault();
function key(e){
  if(!e.isTrusted)return;
  if(e.code==='F8'){
    e.preventDefault();release();stage.blur();notify('focus');return;
  }
  if(!canSend() || !e.code || e.code.length>40)return;
  e.preventDefault();
  const bytes=new TextEncoder().encode(e.code);
  const data=packet(e,e.type==='keydown'?5:6,bytes.length+4);
  data.setUint8(2,e.repeat?1:0);data.setUint8(3,bytes.length);
  new Uint8Array(data.buffer,4).set(bytes);send(data.buffer);
}
stage.onkeydown=stage.onkeyup=key;
stage.onblur=release;window.addEventListener('blur',release);
window.addEventListener('pagehide',end);
notify('loaded');
