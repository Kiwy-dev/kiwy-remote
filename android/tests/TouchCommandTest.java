package dev.kiwy.remote;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

final class TouchCommandTest {
    static byte[] button(int tag,int x,int y){
        return ByteBuffer.allocate(11).order(ByteOrder.LITTLE_ENDIAN).put((byte)tag).putShort((short)0)
            .putShort((short)x).putShort((short)y).putInt(1).array();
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
        byte[] wheel=ByteBuffer.allocate(15).order(ByteOrder.LITTLE_ENDIAN).put((byte)4)
            .putShort((short)0).putInt(0).putFloat(Float.NaN).putFloat(5f).array();
        assert decoder.read(wheel,4700)==null;
        System.out.println("Attended gestures, incomplete packets, release, timeout and scroll passed");
    }
}
