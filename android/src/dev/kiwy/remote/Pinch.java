package dev.kiwy.remote;

// Lock the gesture after crossing the movement threshold. Lifting a finger
// never turns a pinch into a click, a drag or a wheel event.
final class Pinch {
    enum Mode { PENDING, SCROLL, ZOOM }
    Mode mode=Mode.PENDING;
    private float distance,x,y,initial;
    void start(float gap,float cx,float cy,float zoom){
        distance=Math.max(1,gap);x=cx;y=cy;initial=zoom;mode=Mode.PENDING;
    }
    Mode move(float gap,float cx,float cy,float slop){
        if(mode==Mode.PENDING){
            double travel=Math.hypot(x-cx,y-cy);
            double spread=Math.abs(distance-gap);
            if(spread>=slop && spread>travel*.85)mode=Mode.ZOOM;
            else if(travel>=slop && travel>spread)mode=Mode.SCROLL;
        }
        return mode;
    }
    float scale(float gap){return clamp(initial*gap/distance);}
    static float clamp(float z){return Math.max(1f,Math.min(4f,z));}
    static float anchor(float focus,float start,float ratio,int space,float size){
        return anchor(focus,start,ratio,0,space,size);
    }
    static float anchor(float focus,float start,float ratio,float drift,int space,float size){
        if(size<=space)return (space-size)/2f;
        return Math.max(space-size,Math.min(0,focus+drift-(focus-start)*ratio));
    }
}
