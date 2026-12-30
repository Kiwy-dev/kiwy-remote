package dev.kiwy.remote;

/** One in-memory ring, tied to both verified identities. Never persist or renew it. */
final class QuickLockWait {
    static final long LIMIT_MS=55_000;
    enum Result { WAIT, REJECT, ACCEPT }
    private final String request,proof;
    private final long received;

    QuickLockWait(long received,String request,String proof){
        this.received=received;this.request=request;this.proof=proof;
    }
    Result check(long now,String rid,String binding,boolean stillAllowed,boolean visible){
        // elapsedRealtime includes deep sleep, unlike a Handler's delayed callbacks.
        if(now<received || now-received>=LIMIT_MS || !stillAllowed ||
           !request.equals(rid) || proof==null || !proof.equals(binding))return Result.REJECT;
        return visible?Result.ACCEPT:Result.WAIT;
    }
}
