package dev.kiwy.remote;

import java.util.ArrayList;
import java.util.List;

final class QuickPauseTest {
    public static void main(String[] args){
        QuickPause pause=new QuickPause();
        List<String> calls=new ArrayList<>();
        pause.begin(100);
        for(String event:List.of("calling","accepted","offer","answer","open"))
            assert pause.defer(101,()->calls.add(event));
        assert calls.isEmpty();
        assert pause.resume(200);
        assert calls.equals(List.of("calling","accepted","offer","answer","open"));
        assert pause.resume(201) && calls.size()==5;

        Runnable stale=()->{throw new AssertionError("stale signaling");};
        pause.begin(300);
        assert pause.defer(301,stale);
        pause.clear();
        assert pause.resume(302);
        assert !pause.defer(302,stale);

        pause.begin(400);
        assert pause.defer(401,pause::clear);
        assert pause.defer(402,stale);
        assert pause.resume(403);
        pause.begin(500);
        assert pause.defer(501,stale);
        pause.begin(502);
        assert !pause.resume(500+QuickPause.GRACE_MS);
        assert pause.resume(501+QuickPause.GRACE_MS);

        pause.begin(6000);
        assert !pause.defer(6000+QuickPause.GRACE_MS,stale);
        pause.begin(12000);
        for(int i=0;i<QuickPause.CAPACITY;i++)assert pause.defer(12001,stale);
        assert !pause.defer(12002,stale);
        assert pause.resume(12003);
        System.out.println("Quick signaling pause, FIFO, cancellation, expiry and bounds OK");
    }
}
