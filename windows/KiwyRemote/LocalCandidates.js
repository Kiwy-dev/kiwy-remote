'use strict';
// Only the WPF owner supplies a local address, after a per-session opt-in.
// Use that address for a single, unambiguous local mDNS UDP socket when a
// phone cannot resolve .local names. Never rewrite the other peer's SDP.
function kiwyLocalDescription(sdp, localIPv4) {
  if (localIPv4 == null || localIPv4 === '') return sdp;
  if (typeof localIPv4 !== 'string') throw new TypeError('Expected a local IPv4');
  const parts = localIPv4.split('.');
  if (parts.length !== 4 || !parts.every(p => /^(?:0|[1-9][0-9]{0,2})$/.test(p) && +p < 256))
    throw new TypeError('Invalid local IPv4');
  const [a, b] = parts.map(Number);
  if (!(a === 10 || a === 172 && b >= 16 && b <= 31 || a === 192 && b === 168))
    throw new TypeError('Expected a private IPv4');
  const candidate = /^(a=candidate:\S+ 1 udp \d+ )([a-z0-9-]{1,63}\.local\.?)( [1-9]\d{0,4} typ host\b)/gim;
  const names = new Set(Array.from(sdp.matchAll(candidate), m => m[2]));
  if (names.size !== 1) return sdp;
  return sdp.replace(candidate, (_, before, name, after) => before + localIPv4 + after);
}

// Only decide when the browser's own SDP is ready. Never construct or append
// candidates. An mDNS name can be useful on a LAN but is not a public route.
function kiwySnapshotRoute(sdp) {
  let host=false;
  const candidate=/^a=candidate:[^\s]+ 1 udp [1-9]\d{0,9} (\S+) ([1-9]\d{0,4}) typ (host|srflx)(?=\s|$)/gim;
  for(const [,address,port,type] of sdp.matchAll(candidate)){
    if(Number(port)>65535)continue;
    const local=type.toLowerCase()==='host';
    if(/^[a-z0-9][a-z0-9-]{0,62}\.local\.?$/i.test(address)){
      if(local)host=true;
      continue;
    }
    if(address.includes(':')){
      if(!/^[a-f0-9:]+$/i.test(address))continue;
      let ip;
      try{ip=new URL('https://['+address+']/').hostname;}catch{continue;}
      if(/^\[(::|::1)\]$|^\[(ff|fe[89ab]|::ffff:)/i.test(ip))continue;
      if(!local && !/^\[[23][a-f0-9]{3}:/i.test(ip))continue;
    }else{
      const parts=address.split('.');
      if(parts.length!==4 || !parts.every(p=>/^(0|[1-9]\d{0,2})$/.test(p) && +p<=255))continue;
      const [a,b]=parts.map(Number);
      if(!a || a===127 || a>=224 || (a===169 && b===254))continue;
      if(!local && (a===10 || a===172 && b>=16 && b<=31 || a===192 && b===168 ||
          a===100 && b>=64 && b<=127))continue;
    }
    if(!local)return 'srflx';
    host=true;
  }
  return host?'host':null;
}

// Direct exchanges a single snapshot, with no trickle channel. Give other
// interfaces a short grace period after STUN and prefer it over a LAN fallback.
// Server assistance (including TURN) retains its complete-or-timeout policy.
function kiwyGatherLocal(pc,signal,direct,deadlineMs) {
  return new Promise((resolve,reject)=>{
    const start=performance.now();
    let timer,finished=false,publicSince;
    function finish(sdp){
      if(finished)return;
      finished=true;
      clearTimeout(timer);
      signal.removeEventListener('abort',cancel);
      pc.removeEventListener('icecandidate',inspect);
      pc.removeEventListener('icegatheringstatechange',inspect);
      if(sdp)resolve(sdp);else reject(Error('ICE gathering stopped'));
    }
    function cancel(){finish(null);}
    function inspect(){
      if(finished)return;
      if(signal.aborted || pc.signalingState==='closed')return cancel();
      const sdp=pc.localDescription?.sdp || '';
      if(direct && /\styp\s+relay\b/i.test(sdp))return cancel();
      if(pc.iceGatheringState==='complete')return finish(sdp);
      const elapsed=performance.now()-start;
      let next=deadlineMs;
      if(direct){
        const route=kiwySnapshotRoute(sdp);
        if(route==='srflx'){
          publicSince??=elapsed;
          next=Math.min(deadlineMs,Math.max(500,publicSince+200));
        }else{
          publicSince=undefined;
          if(route==='host' || elapsed<5000)next=elapsed<500?500:5000;
        }
        if(elapsed>=deadlineMs && !route)return cancel();
      }
      if(elapsed>=next)return finish(sdp);
      clearTimeout(timer);
      timer=setTimeout(inspect,Math.ceil(next-elapsed));
    }
    signal.addEventListener('abort',cancel);
    if(direct)pc.addEventListener('icecandidate',inspect);
    pc.addEventListener('icegatheringstatechange',inspect);
    inspect();
  });
}
