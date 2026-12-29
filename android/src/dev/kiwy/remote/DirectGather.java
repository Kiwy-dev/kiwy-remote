package dev.kiwy.remote;

import android.os.Handler;
import java.util.function.BooleanSupplier;
import org.webrtc.PeerConnection;
import org.webrtc.SessionDescription;

/** Direct-only fallback for interfaces that never finish ICE. Normal completion
 * still wins. Each owner invalidates its pending work before closing the peer. */
final class DirectGather {
    static void watch(Handler main,PeerConnection peer,BooleanSupplier pending,Runnable publish){
        for(int delay:new int[]{DirectCode.PUBLIC_PROBE_MS,1500,DirectCode.GATHER_BUDGET_MS}){
            main.postDelayed(()->{
                if(!pending.getAsBoolean())return;
                SessionDescription current=peer.getLocalDescription();
                if(current!=null && DirectCode.usableSnapshot(current.description,delay>=DirectCode.GATHER_BUDGET_MS))
                    publish.run();
            },delay);
        }
    }
}
