package dev.kiwy.remote;

/** Pure session permission gates for Quick calls. Never grants control, screen, or file permissions. */
final class QuickSessionPolicy {
    static final int IDLE_FOCUS_RETRY_LIMIT=20;
    final boolean mayAuto,mayOpen,mayFinish,mayRemember;

    private QuickSessionPolicy(boolean mayAuto,boolean mayOpen,boolean mayFinish,boolean mayRemember){
        this.mayAuto=mayAuto;
        this.mayOpen=mayOpen;
        this.mayFinish=mayFinish;
        this.mayRemember=mayRemember;
    }

    static boolean mayAuto(boolean incoming,boolean temporary,boolean trusted){
        return incoming && !temporary && trusted;
    }

    static boolean mayOpen(boolean incoming,boolean temporary,boolean trusted,
                           boolean automatic,boolean negotiating,boolean exchanged){
        return negotiating && exchanged && (!automatic || mayAuto(incoming,temporary,trusted));
    }

    static boolean mayFinish(boolean incoming,boolean temporary,boolean trusted,
                             boolean automatic,boolean verified){
        return verified && (!automatic || mayAuto(incoming,temporary,trusted));
    }

    static boolean mayRemember(boolean incoming,boolean temporary,boolean trusted,
                               boolean automatic,boolean verified){
        return mayFinish(incoming,temporary,trusted,automatic,verified) && !temporary;
    }

    static boolean keepIdleRetention(boolean retained,boolean visible,boolean locked,boolean finishing){
        return retained && !visible && locked && !finishing;
    }

    static boolean retryIdleFocus(boolean retained,boolean active,boolean hasFocus,boolean finishing,
                                  boolean locked,int retries){
        boolean visible=active && hasFocus && !finishing && !locked;
        return keepIdleRetention(retained,visible,locked,finishing) &&
            active && hasFocus && retries>=0 && retries<IDLE_FOCUS_RETRY_LIMIT;
    }

    static boolean retryUnlockFocus(boolean waiting,boolean active,boolean hasFocus,boolean finishing){
        return waiting && active && hasFocus && !finishing;
    }

    static QuickSessionPolicy evaluate(boolean incoming,boolean temporary,boolean trusted,
                                       boolean automatic,boolean negotiating,
                                       boolean exchanged,boolean verified){
        return new QuickSessionPolicy(
            mayAuto(incoming,temporary,trusted),
            mayOpen(incoming,temporary,trusted,automatic,negotiating,exchanged),
            mayFinish(incoming,temporary,trusted,automatic,verified),
            mayRemember(incoming,temporary,trusted,automatic,verified));
    }
}
