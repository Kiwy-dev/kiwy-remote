package dev.kiwy.remote;

import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.List;

final class DirectVideoPolicyTest {
    private static final class Sent {
        final int serial;
        final VideoProfile profile;
        Sent(int serial,VideoProfile profile){this.serial=serial;this.profile=profile;}
    }

    private static final class FakeDelegate implements DirectVideoPolicy.Delegate {
        boolean allowRequest=true;
        boolean sendSucceeds=true;
        boolean timeoutScheduled;
        int fpsLimit=60;
        VideoProfile shown=VideoProfile.AUTO;
        boolean applying;
        final List<Sent> sent=new ArrayList<>();
        final List<String> statuses=new ArrayList<>();
        final List<VideoProfile> remembered=new ArrayList<>();

        public boolean canRequest(){return allowRequest;}
        public boolean sendConfig(int serial,VideoProfile profile){
            if(!sendSucceeds)return false;
            sent.add(new Sent(serial,profile));
            return true;
        }
        public void scheduleTimeout(){timeoutScheduled=true;}
        public void cancelTimeout(){timeoutScheduled=false;}
        public void setFPSLimit(int limit){fpsLimit=limit;}
        public void showProfile(VideoProfile profile,boolean applying){this.shown=profile;this.applying=applying;}
        public void status(String message){statuses.add(message);}
        public void rememberPreference(VideoProfile preferred){remembered.add(preferred);}
    }

    private static Object parseVersion(String token){
        if("-".equals(token))return null;
        return Integer.valueOf(Integer.parseInt(token));
    }

    public static void main(String[] args) throws Exception {
        List<String> lines=Files.readAllLines(Paths.get("../tests/direct/video-capabilities.txt"));
        assert lines.size()>=16:"Expected at least 16 capability cases";
        for(String line:lines){
            assert !line.isEmpty() && !line.startsWith("#"):line;
            String[] f=line.split(" ",-1);
            assert f.length==7:line;
            Object videoV=parseVersion(f[0]);
            Object fpsV=parseVersion(f[1]);
            boolean verified="1".equals(f[2]);
            boolean host="1".equals(f[3]);
            boolean canRequest="1".equals(f[4]);
            boolean canApply="1".equals(f[5]);
            boolean extended="1".equals(f[6]);
            DirectVideoPolicy.Capabilities caps=DirectVideoPolicy.capabilities(verified,host,videoV,fpsV);
            assert caps.canRequest==canRequest:line;
            assert caps.canApply==canApply:line;
            assert caps.extended==extended:line;
            assert caps.videoSettings()==(canRequest || canApply):line;
            assert caps.peerLimit(120)==(extended?120:60):line;
            assert caps.hostLimit(120)==(extended?120:60):line;
            assert DirectVideoPolicy.canApplyConfig(caps,1,VideoProfile.parse("1080@120"),120)==(canApply && extended):line;
            assert DirectVideoPolicy.canApplyConfig(caps,1,VideoProfile.parse("1080@60"),120)==canApply:line;
        }
        assert !DirectVideoPolicy.capabilities(true,false,"1",1).canRequest;
        assert !DirectVideoPolicy.capabilities(true,true,1,"1").extended;
        assert !DirectVideoPolicy.canApplyConfig(DirectVideoPolicy.capabilities(true,true,1,1),0,VideoProfile.parse("720@60"),120);

        // 1. Separate active/preferred, size edit at 60 fps limit, explicit 60, and rejection without overwriting.
        FakeDelegate d=new FakeDelegate();
        DirectVideoPolicy policy=new DirectVideoPolicy(d);
        policy.onHostLimit(60);
        policy.start(VideoProfile.parse("1080@120"),120);
        assert d.sent.size()==1 && d.sent.get(0).serial==1 && d.sent.get(0).profile.wire().equals("1080@60");
        policy.onResult(1,true,VideoProfile.parse("1080@60"));
        assert policy.activeProfile().wire().equals("1080@60");
        assert policy.preferredProfile().wire().equals("1080@120");
        assert d.remembered.isEmpty();

        policy.request(VideoProfile.parse("720@60"),true);
        assert d.sent.size()==2 && d.sent.get(1).serial==2 && d.sent.get(1).profile.wire().equals("720@60");
        policy.onResult(2,true,VideoProfile.parse("720@60"));
        assert policy.activeProfile().wire().equals("720@60");
        assert policy.preferredProfile().wire().equals("720@120");
        assert d.remembered.size()==1 && d.remembered.get(0).wire().equals("720@120");

        policy.request(VideoProfile.parse("720@60"),false);
        assert d.sent.size()==3 && d.sent.get(2).serial==3;
        policy.onResult(3,true,VideoProfile.parse("720@60"));
        assert policy.preferredProfile().wire().equals("720@60");
        assert d.remembered.size()==2 && d.remembered.get(1).wire().equals("720@60");

        // Rejection, mismatched profile, and stale serial never save preferences.
        policy.onHostLimit(120);
        assert d.sent.size()==3;
        policy.request(VideoProfile.parse("720@120"),false);
        assert d.sent.size()==4 && d.sent.get(3).serial==4;
        policy.onResult(3,true,VideoProfile.parse("720@120")); // stale serial
        assert policy.waiting() && policy.preferredProfile().wire().equals("720@60") && d.remembered.size()==2;
        policy.onResult(4,false,VideoProfile.parse("720@60")); // rejected
        assert !policy.waiting() && policy.preferredProfile().wire().equals("720@60") && d.remembered.size()==2;

        policy.request(VideoProfile.parse("720@120"),false);
        assert d.sent.size()==5 && d.sent.get(4).serial==5;
        policy.onResult(5,true,VideoProfile.parse("720@60")); // mismatched profile
        assert !policy.waiting() && policy.preferredProfile().wire().equals("720@60") && d.remembered.size()==2;

        // 2. Timeout with limit change: preserve pendingPreference, retry adapted with new serial, ignore stale, no loop.
        FakeDelegate d2=new FakeDelegate();
        DirectVideoPolicy p2=new DirectVideoPolicy(d2);
        p2.onHostLimit(120);
        p2.start(VideoProfile.parse("1080@60"),120);
        p2.onResult(1,true,VideoProfile.parse("1080@60"));
        p2.request(VideoProfile.parse("720@120"),false);
        assert d2.sent.size()==2 && d2.sent.get(1).serial==2 && d2.sent.get(1).profile.wire().equals("720@120");
        assert p2.onHostLimit(60);
        p2.adapt();
        assert d2.sent.size()==2; // waiting, deferred until timeout
        p2.onTimeout();
        assert d2.sent.size()==3 && d2.sent.get(2).serial==3 && d2.sent.get(2).profile.wire().equals("720@60");
        p2.onResult(2,true,VideoProfile.parse("720@120")); // stale response for serial 2 must be ignored
        assert p2.preferredProfile().wire().equals("1080@60") && d2.remembered.isEmpty();
        p2.onTimeout(); // second timeout with no further limit change must not loop
        assert d2.sent.size()==3;
        p2.onResult(3,true,VideoProfile.parse("720@60"));
        assert p2.activeProfile().wire().equals("720@60");
        assert p2.preferredProfile().wire().equals("720@120");
        assert d2.remembered.size()==1 && d2.remembered.get(0).wire().equals("720@120");

        // 3. Failed send after timeout must not advance serial or lose pending preference/request.
        FakeDelegate d3=new FakeDelegate();
        DirectVideoPolicy p3=new DirectVideoPolicy(d3);
        p3.onHostLimit(120);
        p3.start(VideoProfile.AUTO,120);
        p3.request(VideoProfile.parse("1080@60"),false);
        assert d3.sent.size()==1 && d3.sent.get(0).serial==1;
        p3.onTimeout();
        d3.sendSucceeds=false;
        p3.request(VideoProfile.parse("480@30"),false);
        assert p3.serial()==1 && p3.pendingProfile().wire().equals("1080@60") && p3.pendingPreference().wire().equals("1080@60");
        p3.onResult(1,true,VideoProfile.parse("1080@60"));
        assert p3.activeProfile().wire().equals("1080@60");
        assert p3.preferredProfile().wire().equals("1080@60");
        assert d3.remembered.size()==1 && d3.remembered.get(0).wire().equals("1080@60");

        // 4. Send failure during limit-change timeout retry must also preserve serial and pending request.
        FakeDelegate d4=new FakeDelegate();
        DirectVideoPolicy p4=new DirectVideoPolicy(d4);
        p4.onHostLimit(120);
        p4.start(VideoProfile.AUTO,120);
        p4.request(VideoProfile.parse("720@120"),false);
        assert p4.serial()==1;
        p4.onHostLimit(60);
        p4.adapt();
        d4.sendSucceeds=false;
        p4.onTimeout();
        assert p4.serial()==1 && p4.pendingProfile().wire().equals("720@120") && p4.pendingPreference().wire().equals("720@120");

        // 5. Regression: restoration to 120 rejected (active stays 1080@60, limit 120), then size edit to 720p
        //    must request 720@60 and save 720@120 only upon confirmation; explicit 60 saves 60.
        FakeDelegate d5=new FakeDelegate();
        DirectVideoPolicy p5=new DirectVideoPolicy(d5);
        p5.onHostLimit(60);
        p5.start(VideoProfile.parse("1080@120"),120);
        assert d5.sent.size()==1 && d5.sent.get(0).serial==1 && d5.sent.get(0).profile.wire().equals("1080@60");
        p5.onResult(1,true,VideoProfile.parse("1080@60"));
        assert p5.onHostLimit(120);
        p5.adapt();
        assert d5.sent.size()==2 && d5.sent.get(1).serial==2 && d5.sent.get(1).profile.wire().equals("1080@120");
        p5.onResult(2,false,VideoProfile.parse("1080@60"));
        assert p5.activeProfile().wire().equals("1080@60");
        assert p5.preferredProfile().wire().equals("1080@120");
        assert d5.remembered.isEmpty();

        p5.request(VideoProfile.parse("720@60"),true);
        assert d5.sent.size()==3 && d5.sent.get(2).serial==3 && d5.sent.get(2).profile.wire().equals("720@60");
        assert d5.remembered.isEmpty() && p5.preferredProfile().wire().equals("1080@120");
        p5.onResult(3,true,VideoProfile.parse("720@60"));
        assert p5.activeProfile().wire().equals("720@60");
        assert p5.preferredProfile().wire().equals("720@120");
        assert d5.remembered.size()==1 && d5.remembered.get(0).wire().equals("720@120");

        p5.request(VideoProfile.parse("720@60"),false);
        assert d5.sent.size()==4 && d5.sent.get(3).serial==4 && d5.sent.get(3).profile.wire().equals("720@60");
        p5.onResult(4,true,VideoProfile.parse("720@60"));
        assert p5.preferredProfile().wire().equals("720@60");
        assert d5.remembered.size()==2 && d5.remembered.get(1).wire().equals("720@60");

        System.out.println("PASS · video capabilities matrix and negotiation policy");
    }
}
