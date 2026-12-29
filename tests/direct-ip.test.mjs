import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';

const local=vm.runInNewContext(readFileSync(new URL('../windows/KiwyRemote/LocalCandidates.js',import.meta.url),'utf8')+'\nkiwyLocalDescription');
const mdns='a=candidate:1 1 udp 2122260223 5200-test.local 55126 typ host generation 0\r\n';
const srflx='a=candidate:2 1 udp 1686052863 192.0.2.8 45931 typ srflx raddr 0.0.0.0 rport 0\r\n';
test('Direct keeps mDNS private by default, even across multiple media lines',()=>{
  for(const addr of [null,undefined,''])assert.equal(local(mdns+srflx,addr),mdns+srflx);
});
test('An opted-in address affects only one local UDP host name',()=>{
  for(const addr of ['10.20.0.30','192.168.1.2','172.16.2.1','172.31.0.15']){
    assert.equal(local(mdns+srflx,addr),mdns.replace('5200-test.local',addr)+srflx);
  }
  for(const s of [mdns+mdns.replace('5200','5300'),mdns.replace('udp','tcp'),
    mdns.replace('5200-test.local','192.0.2.2'),mdns.replace('typ host','typ srflx')])
    assert.equal(local(s,'10.0.0.2'),s);
});
test('Address hints reject non-private, malformed or ambiguous input',()=>{
  for(const value of ['192.0.2.1','100.64.0.1','172.15.0.2','172.32.0.1','127.0.0.1','10.001.1.1',
    '10.4.5.999','10.3.4.5\r\n','10.3.4.5:2','name.local',true,{}])assert.throws(()=>local(mdns,value));
});
