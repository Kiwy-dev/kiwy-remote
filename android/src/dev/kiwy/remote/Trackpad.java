package dev.kiwy.remote;

// Coordinates stay normalized to the entire desktop, even in the zoomed viewport.
final class Trackpad {
    interface Output {
        void pointer(int type,int button,float x,float y);
        void wheel(float dx,float dy,float x,float y);
    }
    final Output out;
    float x=.5f,y=.5f;
    private float startX,startY,lastX,lastY;
    private boolean moving,multi,drag,finished,latched;
    private final float slop;
    private long began;
    Trackpad(Output out,float slop){this.out=out;this.slop=slop;}
    void down(float u,float v,long time){
        releaseGesture();moving=false;multi=false;finished=false;began=time;
        startX=lastX=u;startY=lastY=v;
    }
    void second(float u,float v){
        if(drag){out.pointer(3,0,x,y);drag=false;}
        multi=true;moving=false;
        startX=lastX=u;startY=lastY=v;
    }
    void hold(){
        if(!finished && !moving && !multi && !latched){drag=true;out.pointer(2,0,x,y);}
    }
    boolean dragging(){return drag || latched;}
    void toggleDrag(){
        releaseGesture();
        latched=!latched;
        out.pointer(latched?2:3,0,x,y);
    }
    void click(int button){
        if(dragging()){cancel();return;}
        out.pointer(2,button,x,y);out.pointer(3,button,x,y);
    }
    void step(float dx,float dy){
        x=clamp(x+dx);y=clamp(y+dy);
        out.pointer(1,0,x,y);
    }
    private static float clamp(float value){return Math.min(1,Math.max(0,value));}
    void rebase(float left,float top,float w,float h,float availableWidth,float availableHeight){
        if(w<=0 || h<=0)return;
        if(left+x*w<0 || left+x*w>availableWidth)x=clamp((availableWidth/2-left)/w);
        if(top+y*h<0 || top+y*h>availableHeight)y=clamp((availableHeight/2-top)/h);
    }
    void move(float u,float v,float width,float height,float density){
        if(finished || width<=0 || height<=0)return;
        if(!moving && !drag && Math.hypot(u-startX,v-startY)<slop)return;
        moving=true;
        float dx=u-lastX,dy=v-lastY;lastX=u;lastY=v;
        if(multi){out.wheel(-dx/density*2,-dy/density*2,x,y);return;}
        float speed=(float)Math.hypot(dx,dy)/density;
        float gain=.75f+Math.min(1.5f,speed/10f);
        x=clamp(x+gain*dx/width);y=clamp(y+gain*dy/height);
        out.pointer(1,0,x,y);
    }
    // Return the dispatched click button, or -1 for a drag, scroll, pinch or cancellation.
    int up(long time){
        if(finished)return -1;
        int button=-1;
        if(!moving && !dragging() && time-began<500){
            button=multi?2:0;
            out.pointer(2,button,x,y);out.pointer(3,button,x,y);
        }
        releaseGesture();return button;
    }
    void cancel(){
        releaseGesture();
        if(latched)out.pointer(3,0,x,y);
        latched=false;
    }
    private void releaseGesture(){
        if(drag)out.pointer(3,0,x,y);
        finished=true;drag=false;
    }
    static int[] fit(int width,int height,int videoWidth,int videoHeight,float zoom){
        float scale=Math.min((float)width/videoWidth,(float)height/videoHeight)*zoom;
        return new int[]{Math.max(1,Math.round(videoWidth*scale)),Math.max(1,Math.round(videoHeight*scale))};
    }
    static float offset(int available,int content,float cursor){
        if(content<=available)return (available-content)/2f;
        return Math.max(available-content,Math.min(0,available/2f-content*cursor));
    }
}
