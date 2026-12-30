// No disk directory. Only live sockets can be called. Persist the minimum
// public routing state in socket attachments across Durable Object hibernation.
import { createHash, randomBytes } from 'node:crypto';
import { Buffer } from 'node:buffer';

const hash = s => createHash('sha256').update(s,'utf8').digest('hex');
export function identity(key) {
  const tag = hash('kiwy-quick-v2:'+key);
  return {tag, id:String(parseInt(tag.slice(0,12),16)%1e12).padStart(12,'0')};
}
const send = (ws,body) => { try { ws.send(JSON.stringify(body)); } catch { /* handled on close */ } };
const error = (ws,reason='invalid') => send(ws,{t:'error',reason});
const save = (ws,s) => ws.serializeAttachment(s);
function limited(s,field,now,limit) {
  if (!s[field] || s[field].until<=now) s[field]={n:0,until:now+60000};
  return ++s[field].n>limit;
}
function validPeer(m) {
  return typeof m.key==='string' && /^[0-9a-f]{64}$/.test(m.key) &&
    ['macos','android','windows'].includes(m.platform) &&
    typeof m.name==='string' && m.name.length<=48 && m.name.trim().length>0 &&
    !/[\p{Cc}\p{Cf}\p{Cs}\p{Zl}\p{Zp}]/u.test(m.name);
}
export class Lobby {
  constructor(sockets=[],clock=Date.now) {
    this.clock=clock;
    this.live=new Map();
    this.directory=new Map();
    this.starts=new Map();
    this.checks=new Map();
    for(const ws of sockets) {
      const s=ws.deserializeAttachment();
      if (!s || ws.readyState>=2) continue;
      this.live.set(ws,s);
      if (s.peer) this.directory.set(s.peer.id,ws);
      if (s.waiting) this.checks.set(s.waiting.id,ws);
    }
  }
  open(ws,address) {
    const now=this.clock();
    this.sweep(now);
    const source=hash('source:'+address);
    const n=[...this.live.values()].filter(s=>s.source===source).length;
    const count=this.starts.get(source)??{};
    if (this.live.size>=256 || n>=12 || this.starts.size>=4096 ||
        limited(count,'opens',now,30)) return false;
    this.starts.set(source,count);
    const s={source,until:now+10000};
    this.live.set(ws,s);
    save(ws,s);
    return true;
  }
  close(ws) {
    const s=this.live.get(ws);
    if (!s) return;
    this.live.delete(ws);
    if (s.waiting && this.checks.get(s.waiting.id)===ws) this.checks.delete(s.waiting.id);
    if (s.peer && this.directory.get(s.peer.id)===ws) {
      this.directory.delete(s.peer.id);
      const pending=this.checks.get(s.peer.id);
      if (pending) this.register(pending,this.live.get(pending).waiting);
    }
    if (s.call) {
      // A peer can leave signaling before the other peer has seen DTLS open.
      // Once answered, the remaining peer can finish without signaling.
      if (s.call.phase!=='answered') this.finish(s.call,'offline');
      else {
        const other=this.directory.get(s.call.other);
        const p=this.live.get(other);
        if (p?.call?.rid===s.call.rid && p.call.done) this.finish(p.call,'complete');
      }
    }
  }
  finish(call,reason) {
    for(const [ws,s] of this.live) {
      if(s.call?.rid!==call.rid) continue;
      delete s.call;
      save(ws,s);
      send(ws,{t:'end',rid:call.rid,reason});
    }
  }
  drop(ws,reason) {
    error(ws,reason);
    this.close(ws);
    try { ws.close(1008,reason); } catch {}
  }
  register(ws,peer) {
    const s=this.live.get(ws);
    if (s.waiting) this.checks.delete(peer.id);
    delete s.waiting;
    delete s.until;
    s.peer=peer;
    this.directory.set(peer.id,ws);
    save(ws,s);
    send(ws,{t:'hello',id:peer.id,tag:peer.tag});
  }
  // A new socket must prove the full identity, never just its numeric address.
  // Only probe idle clients that understand ping. A live client always wins.
  recover(ws,peer,old,now) {
    const s=this.live.get(ws), original=this.live.get(old);
    if (!s.canProbe || !(original.canProbe || original.peer.platform==='macos') ||
        original.peer.tag!==peer.tag || original.peer.platform!==peer.platform ||
        original.call || this.checks.has(peer.id)) return this.drop(ws,'duplicate');
    s.waiting=peer;
    s.until=now+5000;
    this.checks.set(peer.id,ws);
    save(ws,s);
    send(old,{t:'ping'});
  }
  sweep(now=this.clock()) {
    for (const [key,count] of this.starts) if (count.opens.until<=now) this.starts.delete(key);
    for (const [ws,s] of this.live) {
      if (s.waiting && s.until<=now) {
        const old=this.directory.get(s.waiting.id);
        const prior=this.live.get(old);
        if (!prior) this.register(ws,s.waiting);
        else if (prior.call || prior.peer.tag!==s.waiting.tag ||
                 prior.peer.platform!==s.waiting.platform) this.drop(ws,'duplicate');
        else {
          // Removing an unresponsive listener releases its pending registration.
          this.close(old);
          try { old.close(1000,'offline'); } catch {}
        }
      } else if (!s.peer && s.until<=now) this.drop(ws,'expired');
      else if (s.call?.until<=now) this.finish(s.call,'timeout');
    }
  }
  nextDeadline() {
    let next=Infinity;
    for (const s of this.live.values()) next=Math.min(next,s.until??s.call?.until??Infinity);
    return next;
  }
  message(ws,data) {
    const now=this.clock();
    this.sweep(now);
    const s=this.live.get(ws);
    if (!s) return;
    if (typeof data!=='string'||data.length>32768||Buffer.byteLength(data)>32768) return this.drop(ws,'invalid');
    if (limited(s,'frames',now,90)) return this.drop(ws,'limit');
    save(ws,s);
    let m;
    try { m=JSON.parse(data); } catch { return this.drop(ws,'invalid'); }
    if (!m || typeof m.t!=='string') return error(ws);
    if (!s.peer) {
      if (m.t!=='hello'||!validPeer(m)) return this.drop(ws,'invalid');
      const {id,tag}=identity(m.key);
      if (s.waiting) return this.drop(ws,'invalid');
      s.canProbe=m.recover==='1';
      const peer={id,tag,name:m.name.trim(),platform:m.platform};
      const old=this.directory.get(id);
      if (old) return this.recover(ws,peer,old,now);
      return this.register(ws,peer);
    }
    const pending=this.checks.get(s.peer.id);
    if (pending) this.drop(pending,'duplicate');
    if (m.t==='pong') return;
    if (m.t==='ping') return send(ws,{t:'pong'});
    if (m.t==='call') {
      if (s.call) return error(ws,'busy');
      const over=limited(s,'calls',now,8);
      save(ws,s);
      if (over) return error(ws,'limit');
      if (typeof m.id!=='string'||!/^\d{12}$/.test(m.id)||s.peer.id===m.id) return error(ws);
      const other=this.directory.get(m.id), p=this.live.get(other);
      if (!p) return error(ws,'offline');
      if (p.call || this.checks.has(m.id)) return error(ws,'busy');
      const blocked=limited(p,'rings',now,12);
      save(other,p);
      if (blocked) return error(ws,'busy');
      const rid=randomBytes(16).toString('hex');
      const common={rid,phase:'ring',until:now+60000};
      s.call={...common,recipient:false,other:p.peer.id};
      p.call={...common,recipient:true,other:s.peer.id};
      save(ws,s); save(other,p);
      send(ws,{t:'calling',rid,peer:p.peer});
      return send(other,{t:'ring',rid,peer:s.peer});
    }
    const c=s.call;
    if (!c || m.rid!==c.rid) return error(ws,'expired');
    const {rid}=c;
    const other=this.directory.get(c.other), p=this.live.get(other);
    if (m.t==='cancel') return this.finish(c,'cancelled');
    if (m.t==='done' && c.phase==='answered') {
      c.done=true;
      if (p?.call?.rid!==rid || p.call.done) return this.finish(c,'complete');
      return save(ws,s);
    }
    if (!p?.call || p.call.rid!==rid) return this.finish(c,'offline');
    if (c.phase==='ring' && c.recipient) {
      if (m.t==='reject') return this.finish(c,'rejected');
      if (m.t!=='accept') return error(ws);
      for(const call of [c,p.call]) Object.assign(call,{phase:'accepted',until:now+120000});
      save(ws,s); save(other,p);
      for (const dest of [ws,other]) send(dest,{t:'accepted',rid});
      return;
    }
    if (typeof m.code!=='string' || m.code.length>24576) return error(ws);
    if (m.t==='offer' && c.recipient && c.phase==='accepted') {
      const match=/^K1O\.(\d{10})\.[A-Za-z0-9_-]+$/.exec(m.code);
      if (!match || +match[1]*1000<=now || +match[1]*1000>now+360000) return error(ws);
      for(const call of [c,p.call]) Object.assign(call,{phase:'offered',hash:hash(m.code),exp:match[1]});
    } else if (m.t==='answer' && !c.recipient && c.phase==='offered') {
      const match=/^K1A\.(\d{10})\.([a-f0-9]{64})\.[A-Za-z0-9_-]+$/.exec(m.code);
      if (!match || match[1]!==c.exp || +c.exp*1000<=now || match[2]!==c.hash) return error(ws);
      c.phase=p.call.phase='answered';
    } else return error(ws);
    save(ws,s); save(other,p);
    send(other,{t:m.t,rid,code:m.code});
  }
}
