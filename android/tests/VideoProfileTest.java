package dev.kiwy.remote;

import java.util.HashMap;
import java.util.Map;

final class VideoProfileTest {
    public static void main(String[] args){
        for(int l:VideoProfile.LINES)for(int r:VideoProfile.RATES){
            VideoProfile v=VideoProfile.parse(l+"@"+r);
            assert v!=null && v.wire().equals(l+"@"+r) && v.fps()==(r==0?30:r);
            int[] a=v.fit(2560,1440),b=v.fit(1440,2560);
            assert a[0]==b[1] && a[1]==b[0] && a[0]%2==0 && a[1]%2==0;
            assert a[1]==(l==0?900:l);
            assert v.fit(640,360)[0]==640;
            int[] phone=v.fit(1440,3200);
            assert phone[1]<=(l==0?1600:l==480?854:l==720?1280:1920);
            assert Math.abs((double)phone[0]/phone[1]-0.45)<0.005;
        }
        for(String bad:new String[]{null,"","-1@30","0@90","720@060","480@","720@24@1","1234@1"})
            assert VideoProfile.parse(bad)==null;
        Map<String,Object> video=new HashMap<>();
        video.put("jitter",Double.NaN);video.put("ip","never shown");
        assert VideoProfile.metrics(video,-1).isEmpty();
        video.put("framesPerSecond",24);video.put("framesDropped",0);video.put("jitter",0.006);
        assert VideoProfile.metrics(video,0.053).equals("24 fps · Ida y vuelta 53 ms · Variación 6 ms · Descartados 0");
        System.out.println("PASS · video presets, portrait, aspect ratio, auto, validation and metrics");
    }
}
