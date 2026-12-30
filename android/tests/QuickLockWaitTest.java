package dev.kiwy.remote;

import static dev.kiwy.remote.QuickLockWait.Result.*;

final class QuickLockWaitTest {
    public static void main(String[] args){
        String request="a".repeat(32),scope=DirectCode.hash("https://example.test");
        String local="1".repeat(64),caller="2".repeat(64);
        QuickProfile remote=new QuickProfile(QuickProfile.number(caller),caller,"Oficina","macos");
        String proof=QuickTrust.binding(scope,QuickProfile.number(local),local,remote);
        QuickLockWait pending=new QuickLockWait(100,request,proof);
        assert pending.check(101,request,proof,true,false)==WAIT;
        assert pending.check(102,request,proof,false,true)==REJECT;
        assert pending.check(103,"b".repeat(32),proof,true,true)==REJECT;
        assert pending.check(104,request,null,true,true)==REJECT;
        String otherCaller=caller.substring(0,12)+"3".repeat(52);
        QuickProfile replaced=new QuickProfile(remote.id,otherCaller,remote.name,remote.platform);
        String otherProof=QuickTrust.binding(scope,QuickProfile.number(local),local,replaced);
        assert pending.check(105,request,otherProof,true,true)==REJECT;
        String otherLocal=local.substring(0,12)+"4".repeat(52);
        assert pending.check(106,request,QuickTrust.binding(scope,QuickProfile.number(local),otherLocal,remote),true,true)==REJECT;
        assert pending.check(107,request,QuickTrust.binding(DirectCode.hash("https://second.test"),QuickProfile.number(local),local,remote),true,true)==REJECT;
        assert pending.check(99,request,proof,true,true)==REJECT;
        assert pending.check(55_099,request,proof,true,false)==WAIT;
        assert pending.check(55_099,request,proof,true,true)==ACCEPT;
        assert pending.check(55_100,request,proof,true,true)==REJECT;
        assert pending.check(90_100,request,proof,true,false)==REJECT;
        System.out.println("Quick lock wait · focus, expiration, revocation, request and identity binding OK");
    }
}
