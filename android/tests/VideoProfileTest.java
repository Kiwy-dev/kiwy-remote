package dev.kiwy.remote;

import java.util.HashMap;
import java.util.Map;

final class VideoProfileTest {
    public static void main(String[] args) throws java.io.IOException {
        for(int l:VideoProfile.LINES)for(int r:VideoProfile.RATES){
            VideoProfile v=VideoProfile.parse(l+"@"+r);
            assert v!=null && v.wire().equals(l+"@"+r) && v.fps()==(r==0?60:r);
            int[] a=v.fit(2560,1440),b=v.fit(1440,2560);
            assert a[0]==b[1] && a[1]==b[0] && a[0]%2==0 && a[1]%2==0;
            assert a[1]==(l==0?900:l);
            assert v.fit(640,360)[0]==640;
            int[] phone=v.fit(1440,3200);
            assert phone[1]<=(l==0?1600:l==480?854:l==720?1280:1920);
            assert Math.abs((double)phone[0]/phone[1]-0.45)<0.005;
        }
        for(String bad:new String[]{null,"","-1@30","0@121","1080@0120","720@144","720@060","480@","720@24@1","1234@1"})
            assert VideoProfile.parse(bad)==null;
        for(String line:java.nio.file.Files.readAllLines(java.nio.file.Paths.get("../tests/direct/video-profiles.txt"))){
            if(line.startsWith("#"))continue;
            String[] fields=line.split(" ");
            int host=VideoProfile.peerLimit(Integer.valueOf(fields[2]),fields[1].equals("1"));
            int limit=Math.min(host,VideoProfile.displayLimit(Double.parseDouble(fields[0])));
            VideoProfile requested=VideoProfile.parse(fields[3]);
            assert requested.limited(limit).wire().equals(fields[4]) && requested.wire().equals(fields[3]):line;
        }
        assert VideoProfile.displayLimit(Double.NaN)==60 && VideoProfile.displayLimit(Double.POSITIVE_INFINITY)==60;
        assert VideoProfile.peerLimit(null,true)==60 && VideoProfile.peerLimit("120",true)==60;
        assert VideoProfile.displayLimit(60,90f,119.88f)==120;
        assert VideoProfile.displayLimit(60,Float.NaN,Float.POSITIVE_INFINITY)==60;
        VideoProfile saved=VideoProfile.parse("1080@120"),active=saved.limited(60);
        assert saved.withLines(active).wire().equals("1080@120");
        assert saved.withLines(VideoProfile.parse("720@60")).wire().equals("720@120");
        assert VideoProfile.parse("1080@0").withLines(VideoProfile.parse("720@60")).wire().equals("720@0");
        Map<String,Object> video=new HashMap<>();
        video.put("jitter",Double.NaN);video.put("ip","never shown");
        assert VideoProfile.metrics(video,-1).isEmpty();
        video.put("framesPerSecond",24);video.put("framesDropped",0);video.put("jitter",0.006);
        assert VideoProfile.metrics(video,0.053).equals("24 fps · Ida y vuelta 53 ms · Variación 6 ms · Descartados 0");
        assert VideoProfile.PLAYOUT_DELAY_ENABLED;
        assert VideoProfile.sendFieldTrials().equals("WebRTC-ForceSendPlayoutDelay/min_ms:0,max_ms:40/");
        assert VideoProfile.receiveFieldTrials().equals("WebRTC-ForcePlayoutDelay/min_ms:0,max_ms:40/");
        assert VideoProfile.sendFieldTrials(true).equals("WebRTC-ForceSendPlayoutDelay/min_ms:0,max_ms:40/");
        assert VideoProfile.receiveFieldTrials(true).equals("WebRTC-ForcePlayoutDelay/min_ms:0,max_ms:40/");
        assert VideoProfile.sendFieldTrials(false).isEmpty();
        assert VideoProfile.receiveFieldTrials(false).isEmpty();
        assert VideoProfile.playoutFieldTrial("WebRTC-ForcePlayoutDelay",true,0,0).equals("WebRTC-ForcePlayoutDelay/min_ms:0,max_ms:0/");
        assert VideoProfile.playoutFieldTrial("WebRTC-ForcePlayoutDelay",true,-1,40).isEmpty();
        assert VideoProfile.playoutFieldTrial("WebRTC-ForcePlayoutDelay",true,50,40).isEmpty();
        assert VideoProfile.playoutFieldTrial("WebRTC-ForceSendPlayoutDelay",false,0,40).isEmpty();
        System.out.println("PASS · video presets, portrait, aspect ratio, auto, validation, metrics and field trials");
    }
}
