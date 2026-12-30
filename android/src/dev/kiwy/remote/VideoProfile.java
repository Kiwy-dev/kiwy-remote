package dev.kiwy.remote;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/** Limits for the transmitted picture only. Values outside these presets are never applied. */
final class VideoProfile {
    static final int[] LINES={0,480,720,1080};
    static final int[] RATES={0,15,24,30,60,90,120};
    static final VideoProfile AUTO=new VideoProfile(0,0);
    // Only used by the video-only assistance factories on the pinned WebRTC SDK.
    // Delay hints are in ms. Leave the legacy desktop and audio factories alone.
    static final boolean PLAYOUT_DELAY_ENABLED=true;
    static final int PLAYOUT_DELAY_MIN_MS=0;
    static final int PLAYOUT_DELAY_MAX_MS=40;
    static String sendFieldTrials(){return sendFieldTrials(PLAYOUT_DELAY_ENABLED);}
    static String sendFieldTrials(boolean enabled){
        return playoutFieldTrial("WebRTC-ForceSendPlayoutDelay",enabled,PLAYOUT_DELAY_MIN_MS,PLAYOUT_DELAY_MAX_MS);
    }
    static String receiveFieldTrials(){return receiveFieldTrials(PLAYOUT_DELAY_ENABLED);}
    static String receiveFieldTrials(boolean enabled){
        return playoutFieldTrial("WebRTC-ForcePlayoutDelay",enabled,PLAYOUT_DELAY_MIN_MS,PLAYOUT_DELAY_MAX_MS);
    }
    static String playoutFieldTrial(String name,boolean enabled,int minMs,int maxMs){
        if(!enabled || minMs<0 || maxMs<minMs)return "";
        return name+"/min_ms:"+minMs+",max_ms:"+maxMs+"/";
    }
    final int lines,rate;
    private VideoProfile(int lines,int rate){this.lines=lines;this.rate=rate;}
    static VideoProfile parse(String value){
        if(value==null || value.length()>8)return null;
        for(int l:LINES)for(int r:RATES)if((l+"@"+r).equals(value))return new VideoProfile(l,r);
        return null;
    }
    String wire(){return lines+"@"+rate;}
    static int displayLimit(double hz,float... alternatives){
        if(alternatives!=null)for(float other:alternatives)if(Float.isFinite(other) && other>hz)hz=other;
        if(!Double.isFinite(hz) || hz<=0)return 60;
        // Permit fractional timings such as 59.94 and 119.88 Hz.
        int limit=15;
        for(int r:RATES)if(r>0 && r<=hz+0.2)limit=r;
        return limit;
    }
    static int peerLimit(Object advertised,boolean extended){
        if(extended && advertised instanceof Integer){
            int limit=(Integer)advertised;
            if(limit>=15 && limit<=120)return displayLimit(limit);
        }
        return 60;
    }
    VideoProfile limited(int ceiling){
        int effective=0;
        for(int r:RATES)if(r<=Math.min(rate,ceiling))effective=r;
        return new VideoProfile(lines,effective);
    }
    VideoProfile withLines(VideoProfile next){
        return next==null?this:new VideoProfile(next.lines,rate);
    }
    int fps(){return rate==0?60:rate;}
    String label(){return (lines==0?"Auto":lines+"p")+" · "+(rate==0?"Auto":rate+" fps");}

    int[] fit(int width,int height){
        if(width<2 || height<2)throw new IllegalArgumentException();
        int limit=lines==480?854:lines==720?1280:lines==1080?1920:1600;
        double scale=Math.min(1d,(double)limit/Math.max(width,height));
        if(lines!=0)scale=Math.min(scale,(double)lines/Math.min(width,height));
        return new int[]{Math.max(2,(int)(width*scale)/2*2),Math.max(2,(int)(height*scale)/2*2)};
    }

    // No IDs, network addresses or arbitrary strings from WebRTC enter the panel.
    static String metrics(Map<String,Object> video,Object rtt){
        List<String> parts=new ArrayList<>();
        metric(parts,video.get("framesPerSecond"),""," fps",1);
        metric(parts,rtt,"Ida y vuelta "," ms",1000);
        metric(parts,video.get("jitter"),"Variación "," ms",1000);
        metric(parts,video.get("framesDropped"),"Descartados ","",1);
        return String.join(" · ",parts);
    }
    private static void metric(List<String> parts,Object field,String start,String end,int scale){
        if(!(field instanceof Number))return;
        double value=((Number)field).doubleValue()*scale;
        if(Double.isFinite(value) && value>=0)parts.add(start+Math.round(value)+end);
    }
}
