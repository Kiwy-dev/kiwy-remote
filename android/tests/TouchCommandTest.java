package dev.kiwy.remote;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

final class TouchCommandTest {
    static byte[] button(int tag,int x,int y){
        return ByteBuffer.allocate(11).order(ByteOrder.LITTLE_ENDIAN).put((byte)tag).putShort((short)0)
            .putShort((short)x).putShort((short)y).putInt(1).array();
    }
    static byte[] wheel(float dx,float dy){
        return ByteBuffer.allocate(15).order(ByteOrder.LITTLE_ENDIAN).put((byte)4)
            .putShort((short)0).putInt(0).putFloat(dx).putFloat(dy).array();
    }
    public static void main(String[] args){
        TouchCommand.Decoder decoder=new TouchCommand.Decoder();
        byte[] down=button(2,8192,16384),up=button(3,32768,49152);
        assert decoder.read(up,50)==null;
        assert decoder.read(down,110)==null;
        TouchCommand drag=decoder.read(up,300);
        assert drag.millis==190 && Math.abs(0.125-drag.fromX)<0.001 && Math.abs(0.75-drag.toY)<0.001;
        assert decoder.read(up,330)==null;
        assert decoder.read(down,500)==null;
        decoder.reset();
        assert decoder.read(up,550)==null;
        assert decoder.read(down,600)==null;
        assert decoder.read(up,4600)==null;
        for(int n=0;n<=20;n++)assert decoder.read(new byte[n],1)==null;
        assert decoder.read(wheel(Float.NaN,5f),4700)==null;
        assert decoder.read(wheel(0,0),4700)==null;
        byte[] move=new byte[10];move[0]=1;
        assert decoder.canSkip(move,false) && decoder.canSkip(wheel(0,1),true);
        assert !decoder.canSkip(wheel(0,1),false) && !decoder.canSkip(down,true);
        assert decoder.read(down,5000)==null;
        assert !decoder.canSkip(move,false) && !decoder.canSkip(up,true);
        assert !decoder.canSkip(wheel(0,1),true);
        assert decoder.read(move,5400)==null;
        TouchCommand swipe=decoder.read(up,5900);
        assert swipe.millis==200 && swipe.fromX==drag.fromX && swipe.toY==drag.toY;
        assert decoder.read(up,5901)==null;
        byte[] tap=button(3,8192,16384);
        assert decoder.read(down,6000)==null;
        assert decoder.read(tap,6130).millis==50;
        assert decoder.read(down,6200)==null;
        assert decoder.read(tap,6800).millis==600;
        assert decoder.read(down,7000)==null;
        assert decoder.read(button(3,8300,16400),7900).millis==700;
        TouchCommand scroll=decoder.read(wheel(0,5f),8000);
        assert TouchCommand.MIN_INTERVAL_MS==100 && scroll.millis==80;
        assert scroll.fromY>scroll.toY && scroll.fromX==scroll.toX;
        assert decoder.read(down,8200)==null;
        assert decoder.read(wheel(0,1),8220)==null;
        assert decoder.read(up,8240)==null;
        System.out.println("Attended gestures, release, timeout, short taps, long presses, swipes and scroll passed");
    }
}
