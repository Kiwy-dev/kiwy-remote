package dev.kiwy.remote;

import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

final class QuickSessionPolicyTest {
    private static boolean bit(String token){
        if("1".equals(token))return true;
        if("0".equals(token))return false;
        throw new AssertionError("Expected binary token, got: "+token);
    }

    public static void main(String[] args)throws Exception{
        List<String> lines=Files.readAllLines(Paths.get("../tests/direct/session-permissions.txt"));
        assert lines.size()>=18:"Expected at least 18 distinct rows";
        Set<String> seen=new HashSet<>();
        for(String line:lines){
            assert !line.isEmpty() && !line.startsWith("#"):line;
            String[] f=line.split(" ",-1);
            assert f.length==11:line;
            boolean incoming=bit(f[0]);
            boolean temporary=bit(f[1]);
            boolean trusted=bit(f[2]);
            boolean automatic=bit(f[3]);
            boolean negotiating=bit(f[4]);
            boolean exchanged=bit(f[5]);
            boolean verified=bit(f[6]);
            boolean mayAuto=bit(f[7]);
            boolean mayOpen=bit(f[8]);
            boolean mayFinish=bit(f[9]);
            boolean mayRemember=bit(f[10]);
            assert seen.add(f[0]+f[1]+f[2]+f[3]+f[4]+f[5]+f[6]):"Duplicate input row: "+line;

            QuickSessionPolicy policy=QuickSessionPolicy.evaluate(
                incoming,temporary,trusted,automatic,negotiating,exchanged,verified);
            assert policy.mayAuto==mayAuto:line;
            assert policy.mayOpen==mayOpen:line;
            assert policy.mayFinish==mayFinish:line;
            assert policy.mayRemember==mayRemember:line;

            assert QuickSessionPolicy.mayAuto(incoming,temporary,trusted)==mayAuto:line;
            assert QuickSessionPolicy.mayOpen(incoming,temporary,trusted,automatic,negotiating,exchanged)==mayOpen:line;
            assert QuickSessionPolicy.mayFinish(incoming,temporary,trusted,automatic,verified)==mayFinish:line;
            assert QuickSessionPolicy.mayRemember(incoming,temporary,trusted,automatic,verified)==mayRemember:line;
        }

        // Exhaustive check of all 128 combinations.
        for(int mask=0;mask<128;mask++){
            boolean incoming=(mask&1)!=0;
            boolean temporary=(mask&2)!=0;
            boolean trusted=(mask&4)!=0;
            boolean automatic=(mask&8)!=0;
            boolean negotiating=(mask&16)!=0;
            boolean exchanged=(mask&32)!=0;
            boolean verified=(mask&64)!=0;
            boolean expectedAuto=incoming && !temporary && trusted;
            boolean expectedOpen=negotiating && exchanged && (!automatic || expectedAuto);
            boolean expectedFinish=verified && (!automatic || expectedAuto);
            boolean expectedRemember=expectedFinish && !temporary;

            QuickSessionPolicy policy=QuickSessionPolicy.evaluate(
                incoming,temporary,trusted,automatic,negotiating,exchanged,verified);
            assert policy.mayAuto==expectedAuto;
            assert policy.mayOpen==expectedOpen;
            assert policy.mayFinish==expectedFinish;
            assert policy.mayRemember==expectedRemember;
            assert QuickSessionPolicy.mayAuto(incoming,temporary,trusted)==expectedAuto;
            assert QuickSessionPolicy.mayOpen(incoming,temporary,trusted,automatic,negotiating,exchanged)==expectedOpen;
            assert QuickSessionPolicy.mayFinish(incoming,temporary,trusted,automatic,verified)==expectedFinish;
            assert QuickSessionPolicy.mayRemember(incoming,temporary,trusted,automatic,verified)==expectedRemember;
        }

        testFocusAndRetention();
        System.out.println("Quick session policy matrix ("+lines.size()+" rows) and exhaustive 128-state truth table passed");
    }

    private static void testFocusAndRetention(){
        // 1. Focus arriving before unlock clears (IDLE retention + WAIT_UNLOCK).
        assert QuickSessionPolicy.keepIdleRetention(true,false,true,false);
        assert QuickSessionPolicy.retryIdleFocus(true,true,true,false,true,0);
        assert QuickSessionPolicy.retryIdleFocus(true,true,true,false,true,QuickSessionPolicy.IDLE_FOCUS_RETRY_LIMIT-1);
        assert !QuickSessionPolicy.retryIdleFocus(true,true,true,false,true,QuickSessionPolicy.IDLE_FOCUS_RETRY_LIMIT);

        long received=10_000L;
        QuickLockWait wait=new QuickLockWait(received,"rid-1","proof-1");
        QuickLockWait.Result earlyFocus=wait.check(received+500L,"rid-1","proof-1",true,false);
        assert earlyFocus==QuickLockWait.Result.WAIT;
        assert QuickSessionPolicy.retryUnlockFocus(earlyFocus==QuickLockWait.Result.WAIT,true,true,false);

        // 2. IDLE retention stops applying on return (visible or unlocked elsewhere or finishing).
        assert !QuickSessionPolicy.keepIdleRetention(true,true,false,false);
        assert !QuickSessionPolicy.retryIdleFocus(true,true,true,false,false,0);
        assert !QuickSessionPolicy.keepIdleRetention(true,false,false,false);
        assert !QuickSessionPolicy.retryIdleFocus(true,false,false,false,false,0);
        assert !QuickSessionPolicy.keepIdleRetention(true,false,true,true);
        assert !QuickSessionPolicy.retryIdleFocus(true,true,true,true,true,0);

        // 3. Valid wait beyond 5 seconds in WAIT_UNLOCK (6s and up to just before 55s), then unlock.
        QuickLockWait.Result at6s=wait.check(received+6_000L,"rid-1","proof-1",true,false);
        assert at6s==QuickLockWait.Result.WAIT;
        assert QuickSessionPolicy.retryUnlockFocus(at6s==QuickLockWait.Result.WAIT,true,true,false);

        QuickLockWait.Result beforeLimit=wait.check(received+QuickLockWait.LIMIT_MS-1L,"rid-1","proof-1",true,false);
        assert beforeLimit==QuickLockWait.Result.WAIT;
        assert QuickSessionPolicy.retryUnlockFocus(beforeLimit==QuickLockWait.Result.WAIT,true,true,false);

        QuickLockWait.Result unlockedAt6s=wait.check(received+6_250L,"rid-1","proof-1",true,true);
        assert unlockedAt6s==QuickLockWait.Result.ACCEPT;
        assert !QuickSessionPolicy.retryUnlockFocus(unlockedAt6s==QuickLockWait.Result.WAIT,true,true,false);

        // 4. Expiration (55s) and revocation reject and never retry.
        QuickLockWait.Result expired=wait.check(received+QuickLockWait.LIMIT_MS,"rid-1","proof-1",true,false);
        assert expired==QuickLockWait.Result.REJECT;
        assert !QuickSessionPolicy.retryUnlockFocus(expired==QuickLockWait.Result.WAIT,true,true,false);
        assert wait.check(received+QuickLockWait.LIMIT_MS,"rid-1","proof-1",true,true)==QuickLockWait.Result.REJECT;

        QuickLockWait.Result revoked=wait.check(received+6_000L,"rid-1","proof-1",false,false);
        assert revoked==QuickLockWait.Result.REJECT;
        assert !QuickSessionPolicy.retryUnlockFocus(revoked==QuickLockWait.Result.WAIT,true,true,false);

        // 5. Pause or focus loss stops retries in both WAIT_UNLOCK and IDLE.
        assert !QuickSessionPolicy.retryUnlockFocus(true,false,true,false);
        assert !QuickSessionPolicy.retryUnlockFocus(true,true,false,false);
        assert !QuickSessionPolicy.retryUnlockFocus(true,true,true,true);
        assert QuickSessionPolicy.keepIdleRetention(true,false,true,false);
        assert !QuickSessionPolicy.retryIdleFocus(true,false,false,false,true,0);
        assert !QuickSessionPolicy.retryIdleFocus(true,true,false,false,true,0);
    }
}
