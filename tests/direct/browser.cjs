// Smoke tests for the bundled Windows WebRTC transport. No WPF or network
// service required. A separate opt-in test checks discovery, never a relay.
const {chromium}=require(process.env.PLAYWRIGHT_PATH || 'playwright');
const {runtime,checkCodes}=require('./interop.cjs');
const assert=require('node:assert/strict');
const {inflateRawSync}=require('node:zlib');
const pause=ms=>new Promise(r=>setTimeout(r,ms));

async function open(browser,code,ice=[]) {
  const endpoint=await runtime(browser);
  await endpoint.post('start',{ice,code});
  return endpoint;
}
async function good(browser){
  const a=await open(browser);
  const offer=(await a.wait('code')).code;
  const b=await open(browser,offer);
  const answer=(await b.wait('code')).code;
  const expected=checkCodes(offer,answer);
  await a.post('answer',{code:answer});
  for(const peer of [a,b]) {
    assert((await peer.wait('open')).check===expected);
    await peer.checkTransport();
  }
  await b.post('approve');
  await pause(150);
  assert(!a.saw('ready') && !b.saw('ready'));
  await a.post('approve');
  for(const status of await Promise.all([a.wait('ready'),b.wait('ready')]))assert(status.expires===0 && status.v===2);
  await a.packet({t:'cancel',id:'f'.repeat(32)});
  assert((await b.read('cancel')).id==='f'.repeat(32));
  await a.post('end');
  await Promise.all([a.wait('end'),b.wait('end')]);
  await a.close();await b.close();
  console.log('PASS · 2 QR-sized codes ('+offer.length+' / '+answer.length+'), DTLS, consent on both sides and closure');
}
async function discover(browser) {
  const a=await open(browser,undefined,[{urls:'stun:stun.cloudflare.com:3478'}]);
  try{
    const code=(await a.wait('code')).code;
    const sdp=inflateRawSync(Buffer.from(code.split('.')[2],'base64url')).toString();
    assert(!/ typ relay\b/.test(sdp));
    console.log(/ typ srflx\b/.test(sdp)?'STUN · server reflexive candidate observed':'STUN · no server reflexive candidate on current network');
  }finally{await a.close();}
}
(async()=>{
  const browser=await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_PATH});
  try{
    await good(browser);
    if(process.argv.includes('--stun'))await discover(browser);
  }finally{await browser.close();}
})().catch(e=>{
  console.error(e.name, e.message?.startsWith('Browser waiting')?e.message:'',
    e.stack?.split('\n').filter(l=>l.includes('/direct/')).join('\n'));
  process.exitCode=1;
});
