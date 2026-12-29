// Two native, synthetic macOS peers. Test-only CA pin for a loopback Worker.
// No actual desktop, secrets or unattended actions.
const {nativePeer}=require('./interop.cjs');
const assert=require('node:assert/strict');
const pause=ms=>new Promise(r=>setTimeout(r,ms));
async function main() {
  if (!process.env.KIWY_TEST_CERT||!process.env.KIWY_DIRECT_FIXTURE) throw Error('Missing fixture configuration');
  const [a,b]=[0,1].map(()=>nativePeer(process.env.KIWY_DIRECT_FIXTURE));
  try {
    a.send('quick',{name:'Equipo A'});
    b.send('quick',{name:'Equipo B'});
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
    console.log('PASS · reconnect using saved identity only, requires fresh consent');
  } finally { await Promise.all([a.close(),b.close()]); }
}
main().catch(e=>{
  console.error(e.name,e.message?.startsWith('Native fixture')?e.message:'',
    e.stack?.split('\n').filter(l=>l.includes('quick.cjs')).join('\n'));
  process.exitCode=1;
});
