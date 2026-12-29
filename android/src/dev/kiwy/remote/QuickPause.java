package dev.kiwy.remote;

import java.util.ArrayDeque;

/** Main-thread handoff only. A short pause must not lose ordered, one-shot signaling. */
final class QuickPause {
    static final long GRACE_MS=5000;
    static final int CAPACITY=8;
    private final ArrayDeque<Runnable> pending=new ArrayDeque<>();
    private long until;

    void begin(long now){
        if(until==0)until=now+GRACE_MS;
    }
    boolean defer(long now,Runnable work){
        if(now>=until || pending.size()>=CAPACITY){clear();return false;}
        pending.addLast(work);
        return true;
    }
    boolean resume(long now){
        if(until!=0 && now>=until){clear();return false;}
        until=0;
        // A cancellation or validation error may clear the rest during delivery.
        while(!pending.isEmpty())pending.removeFirst().run();
        return true;
    }
    void clear(){
        until=0;
        pending.clear();
    }
}
