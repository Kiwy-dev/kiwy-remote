package dev.kiwy.remote;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Translate one deliberate drag or tap. Never execute an incomplete sequence. */
final class TouchCommand {
    final float fromX,fromY,toX,toY;
    final int millis;
    TouchCommand(float x,float y,float endX,float endY,int ms){
        fromX=x;fromY=y;toX=endX;toY=endY;millis=ms;
    }
    static final class Decoder {
        private float x,y;
        private long start;
        private boolean held;
        void reset(){held=false;}
        private static float point(ByteBuffer b){return (b.getShort()&65535)/65535f;}
        private static float clamp(float value){return Math.max(0.08f,Math.min(0.92f,value));}
        TouchCommand read(byte[] packet,long now){
            ByteBuffer b=ByteBuffer.wrap(packet).order(ByteOrder.LITTLE_ENDIAN);
            if(packet.length==11 && (packet[0]==2 || packet[0]==3) && packet[2]==0){
                b.position(3);
                float px=point(b),py=point(b);
                if(packet[0]==2){x=px;y=py;start=now;held=true;return null;}
                if(!held)return null;
                held=false;
                if(now<start || now-start>3000)return null;
                return new TouchCommand(x,y,px,py,(int)Math.max(50,Math.min(700,now-start)));
            }
            if(packet.length==15 && packet[0]==4 && !held){
                b.position(3);
                float px=point(b),py=point(b),dx=b.getFloat(),dy=b.getFloat();
                if(!Float.isFinite(dx)||!Float.isFinite(dy)||(dx==0 && dy==0))return null;
                if((packet[2]&2)==0){px=0.5f;py=0.5f;}
                return new TouchCommand(px,py,clamp(px-Math.signum(dx)*0.16f),clamp(py-Math.signum(dy)*0.16f),160);
            }
            if(packet.length!=10 || packet[0]!=1)reset();
            return null;
        }
    }
}
