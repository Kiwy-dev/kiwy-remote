import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import {service,iceConfig} from '../pairing/server.mjs';

async function setup(t) {
  let now=100;
  const handler=service({clock:()=>now});
  const server=http.createServer(handler);
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  t.after(()=>{handler.dispose();server.close();});
  const post=async(path,body={},token,expected=200)=>{
    const r=await fetch('http://127.0.0.1:'+server.address().port+'/v1/'+path,{method:'POST',headers:{
      'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)});
    assert.equal(r.status,expected,path);
    return r.json();
  };
  const create=()=>post('rooms',{name:'Mac',platform:'macos'});
  const join=(code,status)=>post('join',{name:'Android',platform:'android',code},null,status);
  return {post,create,join,tick:seconds=>{now+=seconds;}};
}
test('pairing requires two confirmations, one user per side, delivery and teardown',async t=>{
  const {post,create,join}=await setup(t);
  const a=await create();
  assert.match(a.code,/^\d{12}$/);assert.match(a.invite,/^[\w-]{32}$/);
  await post('approve',{},a.token,409);
  const b=await join(a.invite);
  await join(a.code,404);
  const aa=await post('state',{},a.token),bb=await post('state',{},b.token);
  assert.match(aa.check,/^\d{6}$/);assert.equal(aa.check,bb.check);assert.equal(aa.peer,'Android');
  assert.equal((await post('approve',{},a.token)).status,'verify');
  const offer={type:'offer',sdp:'v=0\r\n'};
  await post('signal',offer,a.token,409);
  assert.equal((await post('approve',{},b.token)).status,'ready');
  await post('signal',offer,b.token,409);
  await post('signal',offer,a.token);
  assert.equal((await post('state',{},b.token)).sdp,offer.sdp);
  await post('signal',{type:'answer',sdp:'v=0\r\nanswer'},b.token);
  assert.equal((await post('state',{},a.token)).sdp,'v=0\r\nanswer');
  await post('close',{},b.token);
  await post('state',{},a.token,401);
});
test('invitation expires, rooms are independent, approvals do not extend active session', async t=>{
  const {post,create,join,tick}=await setup(t);
  const a=await create(),b=await create();
  const c=await join(a.code);
  await Promise.all([a,c].map(d=>post('approve',{},d.token)));
  tick(181);await join(b.code,404);
  await post('approve',{},a.token);tick(1620);
  await post('state',{},c.token,401);
});
test('joining is single use even under concurrent requests',async t=>{
  const {post,create}=await setup(t);
  const a=await create();
  const statuses=await Promise.all([a.code,a.invite].map(async code=>{
    try{await post('join',{name:'Guest',code});return 200;}catch(e){return e.actual;}
  }));
  assert.deepEqual(statuses.sort(),[200,404]);
});
test('ICE defaults stay local, optional TURN credentials expire with the room',()=>{
  assert.deepEqual(iceConfig({})('room',9),[]);
  const ice=iceConfig({KIWY_TURN:'turns:relay.example:5349',KIWY_TURN_SECRET:'dummy'} )('room',999);
  assert.equal(ice[0].username,'999:room');assert.ok(ice[0].credential);
});
test('control capability is per peer, opt-in and independent of authorization',async t=>{
  const {create,post}=await setup(t);
  const old=await create();
  const current=await post('join',{code:old.code,platform:'android',name:'Phone',control:true});
  const host=await post('state',{},old.token),guest=await post('state',{},current.token);
  assert.equal(host.peerControl,true);
  assert.equal(guest.peerControl,false);
  assert.equal(host.approved,false);
  assert.equal(guest.approved,false);
});
test('all nine platform pairs support opt-in signaling, with teardown on either side',async t=>{
  const {post}=await setup(t);
  const platforms=['windows','android','macos'];
  for (const source of platforms) for (const viewer of platforms){
    const a=await post('rooms',{name:'Share',platform:source,control:true});
    const b=await post('join',{name:'Watch',platform:viewer,control:true,code:a.invite});
    const before=await post('approve',{},b.token);
    assert.equal(before.status,'verify');assert.equal(before.peerPlatform,source);
    const ready=await post('approve',{},a.token);
    assert.equal(ready.peerPlatform,viewer);
    assert.equal(ready.peerControl,true);assert.equal(ready.status,'ready');
    await post('close',{},a.token);await post('state',{},b.token,401);
  }
});
test('verified peers can keep a session for days without input, a single peer cannot',async t=>{
  const {post,create,join,tick}=await setup(t);
  const a=await create(), b=await join(a.code);
  for(const {token} of [a,b]) await post('approve',{},token);
  for(let i=0;i<150;i++){
    tick(1200);
    for(const {token} of [a,b]) assert.equal((await post('state',{},token)).status,'ready');
  }
  tick(1000);await post('state',{},a.token);
  tick(801);await post('state',{},a.token,401);
});
