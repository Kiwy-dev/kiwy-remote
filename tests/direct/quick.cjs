// Two native, synthetic macOS peers. Test-only CA pin for a loopback Worker.
// No actual desktop, persistent credentials or input injection.
const {nativePeer}=require('./interop.cjs');
const assert=require('node:assert/strict');
const pause=ms=>new Promise(r=>setTimeout(r,ms));
async function main() {
  const live=process.argv.includes('--public');
  const origin=live?'https://kiwy-remote-quick.kiwystudio.workers.dev':'https://localhost:18765';
  if ((!live && !process.env.KIWY_TEST_CERT)||!process.env.KIWY_DIRECT_FIXTURE) throw Error('Missing fixture configuration');
  const [a,b]=[0,1].map(()=>nativePeer(process.env.KIWY_DIRECT_FIXTURE));
  try {
    a.send('quick',{origin,name:'Equipo A'});
    b.send('quick',{origin,name:'Equipo B'});
    const [to,from]=await Promise.all([a.wait('number'),b.wait('number')]);
    assert(to.id!==from.id && /^\d{12}$/.test(to.id));
    async function ring(){
      b.send('call',{id:to.id});
      assert((await a.wait('ring')).id===from.id && (await b.wait('calling')).id===to.id);
      await pause(150);
      assert(!a.saw('verified') && !b.saw('verified'));
    }
    await ring();
    a.send('reject');
    await Promise.all([a.wait('error'),b.wait('error')]);
    await ring();
    a.send('take');
    await Promise.all([a.wait('verified'),b.wait('verified')]);
    console.log('PASS · one number, reject, redial, local approval and WebRTC');
    for(const [src,dst,size] of [[a,b,26*1024*1024+31],[b,a,36865]]) {
      src.send('send',{size});
      await dst.wait('file');
      assert(!src.saw('sent'));
      dst.send('accept');
      const [sent,saved]=await Promise.all([src.wait('sent'),dst.wait('saved')]);
      assert(sent.sha===saved.sha && /^[0-9a-f]{64}$/.test(saved.sha));
      console.log('PASS · matching file receipt after signaling disconnect ·',size,'bytes');
    }
    a.send('screen',{control:true});
    await b.wait('granted');
    a.send('revoke');
    await b.wait('revoked');
    console.log('PASS · synthetic screen and revocation');
    a.send('save');
    await a.wait('starred');
    b.send('save');
    await b.wait('starred');
    for(const peer of [a,b])peer.send('hangup');
    await Promise.all([a.wait('closed'),b.wait('closed')]);
    a.send('again');
    assert((await a.wait('number')).id===to.id);
    b.send('redial');
    assert((await a.wait('ring')).id===from.id);
    await pause(200);
    assert(!b.saw('verified') && !a.saw('verified'));
    a.send('take');
    await Promise.all([a.wait('verified'),b.wait('verified')]);
    console.log('PASS · saved devices still require confirmation by default');
    async function restart(){
      for(const peer of [a,b])peer.send('hangup');
      await Promise.all([a.wait('closed'),b.wait('closed')]);
      a.send('again');
      assert((await a.wait('number')).id===to.id);
      b.send('redial');
      assert((await b.wait('calling')).id===to.id);
    }
    a.send('trust');
    await a.wait('trusted');
    await restart();
    assert((await a.wait('automatic')).id===from.id);
    await Promise.all([a.wait('verified'),b.wait('verified')]);
    assert(!a.saw('ring') && !b.saw('granted'));
    b.send('send',{size:123});
    await a.wait('file');
    await pause(200);
    assert(!a.saw('saved') && !b.saw('sent'));
    a.send('accept');
    const [stored,sent]=await Promise.all([a.wait('saved'),b.wait('sent')]);
    assert(stored.sha && stored.sha===sent.sha);
    console.log('PASS · trusted redial proceeds without a ring, file approval still required');
    a.send('untrust');
    await a.wait('untrusted');
    await restart();
    assert((await a.wait('ring')).id===from.id);
    await pause(200);
    assert(!a.saw('verified') && !a.saw('automatic') && !b.saw('verified'));
    a.send('reject');
    await Promise.all([a.wait('error'),b.wait('error')]);
    console.log('PASS · revocation restores the manual prompt and ability to decline');
  } finally { await Promise.all([a.close(),b.close()]); }
}
main().catch(e=>{
  console.error(e.name,e.message?.startsWith('Native fixture')?e.message:'',
    e.stack?.split('\n').filter(l=>l.includes('quick.cjs')).join('\n'));
  process.exitCode=1;
});
