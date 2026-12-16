package dev.kiwy.remote;

import java.util.Arrays;

final class PointerMotionTest {
    public static void main(String[] args){
        float[] rest={1,1,0,0},held=new float[4],pose=new float[4];
        PointerMotion.GRAB.sample(PointerMotion.GRAB.duration,held);
        assert !Arrays.equals(rest,held);
        for(PointerMotion motion:PointerMotion.values()){
            motion.sample(0,pose);
            assert Arrays.equals(pose,motion==PointerMotion.RELEASE?held:rest);
            for(int t=0;t<=motion.duration;t++){
                motion.sample(t,pose);
                assert pose[0]>=.8 && pose[0]<=1.1 && pose[1]>=.8 && pose[1]<=1.1;
                assert Math.abs(pose[2])<=6 && pose[3]>=0 && pose[3]<=1;
            }
            motion.sample(motion.duration,pose);
            assert Arrays.equals(pose,motion==PointerMotion.GRAB?held:rest);
        }
        TrackpadTest sink=new TrackpadTest();
        Trackpad t=new Trackpad(sink,8);
        t.down(0,0,0);assert t.up(40)==0;assert t.up(60)==-1;
        t.down(0,0,0);t.second(0,0);assert t.up(60)==2;
        t.down(0,0,0);t.hold();assert t.up(550)==-1;
        t.down(0,0,0);t.cancel();assert t.up(60)==-1;
        t.down(0,0,0);t.move(50,0,500,400,1);assert t.up(90)==-1;
        sink.expect("2.0","3.0","2.2","3.2","2.0","3.0","1.0");
        System.out.println("Cursor transitions, click buttons and gestures passed");
    }
}
