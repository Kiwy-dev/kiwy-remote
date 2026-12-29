package dev.kiwy.remote;

/** The frame limits match the H.264 table used by the macOS host at 30 fps. */
enum Quality {
    HIGH("Alta",3840,2304,40),
    BALANCED("Equilibrada",2560,1600,16),
    SAVER("Ahorro de datos",1280,800,4);

    final String label;
    final int longSide,shortSide,mbps;
    static final int FPS=30;
    Quality(String label,int longSide,int shortSide,int mbps){
        this.label=label;this.longSide=longSide;this.shortSide=shortSide;this.mbps=mbps;
    }
    static class Size {
        final int width,height,level;
        Size(int width,int height,int level){this.width=width;this.height=height;this.level=level;}
    }
    interface Decoder { boolean supports(int width,int height,int level); }

    // Always check the actual decoder at the source aspect ratio, including portrait monitors.
    Size fit(int width,int height,Decoder decoder){
        if(width<2 || height<2){width=1920;height=1080;}
        double ratio=Math.min(1,Math.min((double)longSide/Math.max(width,height),
                                          (double)shortSide/Math.min(width,height)));
        for(int[] tier:new int[][]{{51,32768,3840,2304},{50,19660,3072,1920},
                                   {42,8704,2048,1280},{40,8192,1920,1088},{32,5120,1600,960},
                                   {31,3600,1280,800}}){
            double scale=Math.min(ratio,Math.min((double)tier[2]/Math.max(width,height),
                                                 (double)tier[3]/Math.min(width,height)));
            int w,h;
            do{
                w=Math.max(2,(int)(width*scale)/2*2);h=Math.max(2,(int)(height*scale)/2*2);
                scale*=.995;
            }while(blocks(w,h)>tier[1]);
            int count=blocks(w,h);
            int required=count<=3600?31:count<=5120?32:count<=8192?40:count<=8704?42:count<=19660?50:51;
            if(required==31 || decoder.supports(w,h,required))return new Size(w,h,required);
        }
        throw new AssertionError("AVC 3.1 fallback missing");
    }
    static int blocks(int w,int h){return ((w+15)/16)*((h+15)/16);}
    static String profile(String id,int level){
        if(id==null || !id.matches("(?i)(42e0|640c|6400)[a-f0-9]{2}") ||
           Integer.parseInt(id.substring(4),16)>=level)return id;
        return id.substring(0,4)+Integer.toHexString(level);
    }
}
