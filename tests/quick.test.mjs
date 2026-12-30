import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {Lobby,identity} from '../pairing/quick/lobby.mjs';
const sha=s=>createHash('sha256').update(s).digest('hex');
class Socket {
  constructor(){this.queue=[];}
  serializeAttachment(s){
    this.data=JSON.stringify(s);
    assert(Buffer.byteLength(this.data)<2048);
  }
  deserializeAttachment(){return JSON.parse(this.data);}
  send(body){this.queue.push(JSON.parse(body));}
  close(){this.closed=true;}
  get(t,reason) {
    const m=this.queue.shift();
    assert.equal(m?.t,t);
    if (reason) assert.equal(m.reason,reason);
    return m;
  }
}
const hello=(key,name='Mac')=>({t:'hello',name,platform:'macos',key});
function scenario(){
  let time=1800000000000;
  const clock=()=>time;
  let lobby=new Lobby([],clock);
  const send=(ws,m)=>lobby.message(ws,JSON.stringify(m));
  const connect=(ip='test')=>{
    const s=new Socket();
    assert(lobby.open(s,ip));
    return s;
  };
  const login=key=>{
    const s=connect();
    send(s,hello(key));
    const {tag,id}=s.get('hello');
    assert.deepEqual({id,tag},identity(key));
    assert(!s.data.includes(key));
    return Object.assign(s,{id,tag});
  };
  const a=login('a'.repeat(64)), b=login('b'.repeat(64));
  const ring=()=>{
    send(b,{t:'call',id:a.id});
    const {rid,peer}=a.get('ring');
    assert.deepEqual(peer,{name:'Mac',platform:'macos',tag:b.tag,id:b.id});
    assert.equal(b.get('calling').rid,rid);
    return rid;
  };
  const accept=rid=>{
    send(a,{t:'accept',rid});
    for(const ws of [a,b]) assert.equal(ws.get('accepted').rid,rid);
  };
  return {a,b,ring,accept,send,login,connect,get lobby(){return lobby;},
    tick(ms){time+=ms;lobby.sweep();},
    wake(){lobby=new Lobby(lobby.live.keys(),clock);}};
}
test('device number uses all 12 positions, including initial zeroes',()=>{
  for(let i=0;i<1000;i++){
    const key=i.toString(16).padStart(64,'0');
    const tag=sha('kiwy-quick-v2:'+key);
    const id=(BigInt('0x'+tag.slice(0,12))%1000000000000n).toString().padStart(12,'0');
    assert.deepEqual(identity(key),{id,tag});
    if(id.startsWith('0')) return;
  }
  assert.fail();
});
test('no offer before consent, no unsolicited answer or forwarding arbitrary data',()=>{
  const {a,b,send,ring,accept,wake}=scenario();
  const rid=ring(),code='K1O.1800000300.cGF5bG9hZA';
  send(b,{t:'accept',rid}); b.get('error','invalid');
  send(a,{t:'offer',rid,code}); a.get('error','invalid');
  send(b,{t:'chunk',rid,data:'test'}); b.get('error','invalid');
  assert(!b.queue.length && !a.queue.length);
  wake(); accept(rid);
  send(b,{t:'offer',rid,code}); b.get('error','invalid');
  send(a,{t:'offer',rid,code,key:'unused'});
  assert.deepEqual(b.get('offer'),{t:'offer',rid,code});
  assert(!a.data.includes(code) && !b.data.includes(code));
  wake();
  send(b,{t:'answer',rid,code:'K1A.1800000300.'+sha('different')+'.QQ'});
  b.get('error','invalid');
  const reply={t:'answer',rid,code:'K1A.1800000300.'+sha(code)+'.QQ'};
  send(b,reply);assert.deepEqual(a.get('answer'),reply);
  send(b,reply);b.get('error','invalid');
  send(b,{t:'done',rid});assert(!a.queue.length);
  send(a,{t:'done',rid}); for (const ws of [a,b]) ws.get('end','complete');
});
test('rejection and stale replies cannot authorize the next request',()=>{
  const {a,b,send,ring,lobby,login}=scenario();
  const rid=ring();
  const c=login('c'.repeat(64));
  send(c,{t:'call',id:a.id});c.get('error','busy');
  send(c,{t:'accept',rid});c.get('error','expired');
  send(a,{t:'reject',rid});for(const ws of [a,b])ws.get('end','rejected');
  const fresh=ring();assert.notEqual(rid,fresh);
  send(a,{t:'accept',rid});a.get('error','expired');
  assert(!b.queue.length);
  lobby.close(a); b.get('end','offline');
  assert.equal(login('a'.repeat(64)).id,a.id);
});
test('no lifetime while available, deadlines apply to pending steps only',()=>{
  const s=scenario();
  const {a,b,send,tick,accept,ring}=s;
  const idle=s.connect();
  tick(10000);idle.get('error','expired');assert(idle.closed);
  tick(31*86400000);s.wake();
  assert.equal(s.lobby.nextDeadline(),Infinity);
  ring();tick(60000);for(const ws of [a,b])ws.get('end','timeout');
  accept(ring());tick(120000);for(const ws of [a,b])ws.get('end','timeout');
  assert.equal(s.lobby.nextDeadline(),Infinity);
  send(b,{t:'cancel',rid:ring()});for(const ws of [a,b])ws.get('end','cancelled');
});
test('duplicate identity, invalid names and binary or abusive messages fail closed',()=>{
  const {connect,send,lobby,a,b}=scenario();
  for (const [h,reason] of [[hello('a'.repeat(64)),'duplicate'],[hello('c'.repeat(64),'A\u202eB'),'invalid'],[hello('bad'),'invalid']]){
    const ws=connect();send(ws,h);ws.get('error',reason);assert(ws.closed);
  }
  for(const data of [new Uint8Array(5),'ñ'.repeat(16385),'not JSON']){
    const ws=connect();lobby.message(ws,data);ws.get('error','invalid');assert(ws.closed);
  }
  for(let n=0;n<9;n++){
    send(b,{t:'call',id:'000000000000'});b.get('error',n<8?'offline':'limit');
  }
  assert(!a.queue.length);
  for(let n=0;n<10;n++) connect();
  assert(!lobby.open(new Socket(),'test'));
});
test('exchange followed by WSS loss leaves the other side free to finish DTLS',()=>{
  const s=scenario();
  const {a,b,ring,send,accept,wake}=s;
  const rid=ring();accept(rid);
  const code='K1O.1800000300.QQ';
  send(a,{t:'offer',rid,code});b.get('offer');
  send(b,{t:'answer',rid,code:'K1A.1800000300.'+sha(code)+'.QQ'});
  a.get('answer');wake();
  s.lobby.close(a);
  assert.equal(b.queue.length,0);
  const again=s.login('a'.repeat(64));
  assert.equal(again.id,a.id);
  send(b,{t:'done',rid});
  b.get('end','complete');
  assert.equal(again.queue.length,0);
  assert.equal(s.lobby.nextDeadline(),Infinity);
});

const resume=(key='a'.repeat(64))=>({...hello(key),recover:'1'});
test('resuming a stale registration keeps the same identity after hibernation and a late close',()=>{
  const s=scenario(), next=s.connect();
  s.send(next,resume());
  s.a.get('ping');
  assert.equal(s.lobby.nextDeadline(),1800000005000);
  s.wake();
  s.tick(4999);
  assert.equal(next.queue.length,0);
  s.send(s.b,{t:'call',id:s.a.id});
  s.b.get('error','busy');
  s.tick(1);
  assert.equal(next.get('hello').id,s.a.id);
  assert(s.a.closed);
  s.lobby.close(s.a);
  s.send(s.b,{t:'call',id:s.a.id});
  next.get('ring');
  s.b.get('calling');
});
test('a responsive listener, a second contender and an active call all prevent takeover',()=>{
  const s=scenario(), next=s.connect(), extra=s.connect();
  s.send(next,resume());
  s.a.get('ping');
  s.send(extra,resume());
  extra.get('error','duplicate');
  s.wake();
  s.send(s.a,{t:'pong'});
  next.get('error','duplicate');
  s.tick(6000);
  const rid=s.ring();
  const later=s.connect();
  s.send(later,resume());
  later.get('error','duplicate');
  s.accept(rid);
  assert(!s.a.closed);
});
test('stopping a probe preserves the old registration, closing a stale listener releases it immediately',()=>{
  const s=scenario(), first=s.connect(), second=s.connect();
  s.send(first,resume());
  s.a.get('ping');
  s.lobby.close(first);
  s.tick(6000);
  assert.equal(s.lobby.directory.get(s.a.id),s.a);
  s.send(second,resume());
  s.a.get('ping');
  s.lobby.close(s.a);
  assert.equal(second.get('hello').id,s.a.id);
  assert.equal(s.lobby.nextDeadline(),Infinity);
});
test('same number with mismatched full tag, platform or legacy mobile cannot replace a listener',()=>{
  for(const field of ['tag','platform','legacy']){
    const s=scenario(), next=s.connect(), peer=s.lobby.live.get(s.a).peer;
    if(field==='tag')peer.tag='f'.repeat(64);
    else peer.platform='android';
    s.send(next,{...resume(),platform:field==='legacy'?'android':'macos'});
    next.get('error','duplicate');
    assert.equal(s.a.queue.length,0);
    assert.equal(s.lobby.directory.get(s.a.id),s.a);
  }
});
