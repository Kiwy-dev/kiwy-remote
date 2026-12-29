package dev.kiwy.remote;

/** Compare sampling intervals, never infer a stuck decoder from an idle desktop. */
final class MediaHealth {
    private long packets,decoded,received;
    private double energy;
    private int stalled;
    boolean stalled(long incoming,long frames){
        if(incoming>received && frames==decoded)stalled++;
        else stalled=0;
        received=incoming;
        decoded=frames;
        return stalled>=3;
    }
    String audio(long count,Double total){
        String state=count<=0?"Sin paquetes de audio":count==packets?"Audio interrumpido":
            total==null?"Recibiendo audio":total>energy?"Audio con señal":"Silencio";
        packets=count;
        if(total!=null)energy=total;
        return state;
    }
}
