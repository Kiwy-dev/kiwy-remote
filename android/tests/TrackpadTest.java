package dev.kiwy.remote;
import java.util.*;

public class TrackpadTest implements Trackpad.Output {
    final List<String> events=new ArrayList<>();
    public void pointer(int type,int button,float x,float y){
        assert x>=0 && x<=1 && y>=0 && y<=1;
        events.add(type+"."+button);
    }
    public void wheel(float dx,float dy,float x,float y){assert dx==-10 && dy==20;events.add("scroll");}
    void expect(String... names){assert events.equals(Arrays.asList(names)):events;events.clear();}
    public static void main(String[] args){new TrackpadTest().test();}
    void test(){
        Trackpad t=new Trackpad(this,8);
        t.down(100,200,0);t.move(104,202,800,600,2);t.up(90);expect("2.0","3.0");
        t.down(0,0,0);t.move(50,50,800,600,2);t.hold();t.up(100);expect("1.0");
        assert t.x>.5 && t.y>.5;
        t.down(0,0,0);t.second(20,40);t.move(30,20,800,600,2);t.up(180);t.up(200);expect("scroll");
        t.down(0,0,0);t.second(50,50);t.up(110);t.up(120);expect("2.2","3.2");
        t.down(0,0,0);t.hold();t.move(-5000,-7000,800,600,2);t.cancel();expect("2.0","1.0","3.0");
        assert t.x==0 && t.y==0;
        t.rebase(-600,-300,1800,900,600,300);
        assert t.x==.5f && t.y==.5f;
        t.rebase(-100,0,1000,400,600,400);
        assert t.x==.5f && t.y==.5f;
        expect();
        t.toggleDrag();t.step(.1f,.1f);t.down(0,0,0);t.hold();t.up(50);
        assert t.dragging();t.toggleDrag();expect("2.0","1.0","3.0");
        assert !t.dragging();t.click(2);expect("2.2","3.2");
        t.toggleDrag();t.cancel();t.cancel();expect("2.0","3.0");
        for(int[] size:new int[][]{{3039,930},{1440,2880},{1440,1360},{2800,480}}){
            int[] video=Trackpad.fit(size[0],size[1],1140,738,1);
            assert video[0]<=size[0] && video[1]<=size[1];
            assert Math.abs((double)video[0]/video[1]-1140.0/738)<.003;
        }
        assert Trackpad.offset(300,600,0)==0;
        assert Trackpad.offset(300,600,1)==-300;
        assert Trackpad.offset(300,600,.5f)==-150;
        System.out.println("Trackpad, scroll, drag, clicks, fit and zoom passed");
    }
}
