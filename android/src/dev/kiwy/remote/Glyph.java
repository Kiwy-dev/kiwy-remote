package dev.kiwy.remote;
import android.graphics.*;
import android.graphics.drawable.Drawable;

/** All icons share a 24 point outline grid. */
final class Glyph extends Drawable {
    final String kind;
    final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);
    Glyph(String kind,int color,int px){
        this.kind=kind;setBounds(0,0,px,px);
        p.setStrokeCap(Paint.Cap.ROUND);p.setStrokeJoin(Paint.Join.ROUND);p.setStrokeWidth(1.85f);
        p.setStyle(Paint.Style.STROKE);p.setColor(color);
    }
    public int getIntrinsicWidth(){return getBounds().width();}
    public int getIntrinsicHeight(){return getBounds().height();}
    public void setAlpha(int a){p.setAlpha(a);}
    public void setColorFilter(ColorFilter c){p.setColorFilter(c);}
    public int getOpacity(){return PixelFormat.TRANSLUCENT;}
    void lines(Canvas c,float... pts){c.drawLines(pts,p);}
    void square(Canvas c,int x,int y){c.drawRoundRect(x,y,x+6,y+6,1,1,p);}
    public void draw(Canvas c){
        c.save();Rect b=getBounds();c.translate(b.left,b.top);c.scale(b.width()/24f,b.height()/24f);
        switch(kind){
            case "menu":lines(c,3,5,21,5,3,12,21,12,3,19,21,19);break;
            case "home": {
                Path path=new Path();path.moveTo(2,10);path.lineTo(12,2);path.lineTo(22,10);
                path.lineTo(21,21);path.lineTo(15,21);path.lineTo(15,14);path.lineTo(9,14);
                path.lineTo(9,21);path.lineTo(3,21);path.close();c.drawPath(path,p);break;
            }
            case "phone":c.drawRoundRect(5,2,19,22,3,3,p);lines(c,10,18,14,18);break;
            case "search":c.drawCircle(10,10,7,p);lines(c,15,15,21,21);break;
            case "bell":{
                Path bell=new Path();bell.moveTo(3,17);bell.quadTo(6,14,6,9);
                bell.cubicTo(6,1,18,1,18,9);bell.quadTo(18,14,21,17);
                bell.close();c.drawPath(bell,p);c.drawArc(10,18,14,22,0,180,false,p);break;
            }
            case "gestures":{
                c.drawArc(4,1,16,13,145,250,false,p);
                Path hand=new Path();hand.moveTo(8,16);hand.lineTo(8,7);hand.cubicTo(8,4,12,4,12,7);
                hand.lineTo(12,11);hand.lineTo(19,13);hand.quadTo(21,14,20,17);hand.lineTo(19,22);
                hand.lineTo(9,22);hand.lineTo(3,16);hand.quadTo(3,13,6,14);hand.close();c.drawPath(hand,p);break;
            }
            case "pencil":{
                Path path=new Path();path.moveTo(3,21);path.lineTo(4,16);path.lineTo(16.5f,3.5f);
                path.quadTo(18,2,19.5f,3.5f);path.lineTo(20.5f,4.5f);path.quadTo(22,6,20.5f,7.5f);
                path.lineTo(8,20);path.close();c.drawPath(path,p);lines(c,14,6,18,10);break;
            }
            case "check":lines(c,4,12,10,18,10,18,20,6);break;
            case "server":
                c.drawRoundRect(2,3,22,10,2,2,p);c.drawRoundRect(2,14,22,21,2,2,p);
                c.drawPoint(6,6.5f,p);c.drawPoint(6,17.5f,p);break;
            case "nodes":
                lines(c,10,7,6,15,14,7,18,15,8,18,16,18);
                c.drawCircle(12,5,3,p);c.drawCircle(5,18,3,p);c.drawCircle(19,18,3,p);break;
            case "cursor":{
                Path path=new Path();path.moveTo(4,3);path.lineTo(21,12);path.lineTo(13,14);
                path.lineTo(10,22);path.close();c.drawPath(path,p);break;
            }
            case "command":
                c.drawRoundRect(8,8,16,16,0,0,p);
                c.drawArc(2,2,8,8,90,270,false,p);c.drawArc(16,2,22,8,180,270,false,p);
                c.drawArc(2,16,8,22,0,270,false,p);c.drawArc(16,16,22,22,270,270,false,p);
                lines(c,8,5,8,8,5,8,8,8,16,5,16,8,19,8,16,8,5,16,8,16,8,16,8,19,19,16,16,16,16,16,16,19);break;
            case "windows":
                for(int x:new int[]{3,13})for(int y:new int[]{3,13})c.drawRoundRect(x,y,x+7,y+7,.8f,.8f,p);
                break;
            case "panel":
                c.drawRoundRect(2,4,22,20,2.5f,2.5f,p);lines(c,9,4,9,20,5,9,6,9,5,12,6,12);break;
            case "folder":
                Path folder=new Path();folder.moveTo(2,19);folder.lineTo(2,5);folder.lineTo(9,5);
                folder.lineTo(12,8);folder.lineTo(22,8);folder.lineTo(22,19);folder.close();c.drawPath(folder,p);
                lines(c,3,11,21,11);break;
            case "qr":
                square(c,3,3);square(c,15,3);square(c,3,15);
                lines(c,15,15,18,15,15,15,15,18,21,16,21,21,18,21,21,21);break;
            case "screen":
                c.drawRoundRect(2,4,22,17,2.5f,2.5f,p);lines(c,12,17,12,21,8,21,16,21);break;
            case "settings":
                lines(c,3,6,6,6,10,6,21,6,3,12,14,12,18,12,21,12,3,18,8,18,12,18,21,18);
                c.drawCircle(8,6,2,p);c.drawCircle(16,12,2,p);c.drawCircle(10,18,2,p);break;
            case "refresh":
                c.drawArc(4,4,20,20,10,310,false,p);
                lines(c,13.3f,6.86f,18.13f,6.86f,18.13f,6.86f,18.13f,2.06f);break;
            case "plus":lines(c,5,12,19,12,12,5,12,19);break;
            case "back":lines(c,4,12,20,12,4,12,10,6,4,12,10,18);break;
            case "next":lines(c,9,6,15,12,15,12,9,18);break;
            case "more":
                p.setStyle(Paint.Style.FILL);for(int i=5;i<21;i+=7)c.drawCircle(i,12,1.7f,p);break;
            case "clipboard":
                c.drawRoundRect(8,2,16,7,2,2,p);lines(c,8,5,5,5,5,5,5,21,5,21,19,21,19,21,19,5,19,5,16,5,9,12,15,12,9,16,13,16);break;
            case "send":
                lines(c,12,3,12,15,7,8,12,3,12,3,17,8,4,14,4,20,4,20,20,20,20,20,20,14);break;
            case "connect":
                lines(c,5,19,19,5,7,5,19,5,19,5,19,17);break;
            case "lock":
                c.drawRoundRect(4,10,20,21,3,3,p);c.drawArc(7,2,17,12,180,180,false,p);
                lines(c,7,7,7,10,17,7,17,10,12,14,12,17);break;
            case "keyboard":
                c.drawRoundRect(1,5,23,19,3,3,p);lines(c,8,16,16,16);
                for(int i=5;i<21;i+=3){c.drawPoint(i,9,p);c.drawPoint(i,12,p);}break;
            case "audio":case "mute":
                lines(c,3,9,6,9,6,9,12,4,12,4,12,20,12,20,6,15,6,15,3,15,3,9,3,15);
                if(kind.equals("mute"))lines(c,16,9,22,15,16,15,22,9);
                else{c.drawArc(9,7,18,17,-45,90,false,p);c.drawArc(4,3,22,21,-45,90,false,p);}break;
            case "exit":
                lines(c,11,4,4,4,4,4,4,20,4,20,11,20,10,12,21,12,17,8,21,12,17,16,21,12);break;
            case "close":lines(c,6,6,18,18,6,18,18,6);break;
            case "star":case "saved":
                Path star=new Path();
                for(int i=0;i<10;i++){
                    double a=(i*36-90)*Math.PI/180,r=(i%2==0?10:5.2);
                    float x=(float)(12+Math.cos(a)*r),y=(float)(12+Math.sin(a)*r);
                    if(i==0)star.moveTo(x,y);else star.lineTo(x,y);
                }
                star.close();if(kind.equals("saved"))p.setStyle(Paint.Style.FILL_AND_STROKE);c.drawPath(star,p);break;
        }
        c.restore();
    }
}
