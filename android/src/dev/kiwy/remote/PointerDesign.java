package dev.kiwy.remote;

import android.graphics.Path;

/** All coordinates are dp relative to the remote click at (0, 0). */
final class PointerDesign {
    static final String[] LABELS={"Menta","Clásico","Órbita"};
    final Path body=new Path(), detail=new Path();
    final int base,accent;
    final float centerX,centerY;
    final boolean radial;

    PointerDesign(int style){
        radial=style==2;
        switch(style){
            case 1:
                centerX=8;centerY=12;
                base=0xffffffff;accent=0xffd7e2ee;
                body.moveTo(0,0);
                body.lineTo(16,15);
                body.quadTo(17,16,15.5f,16);
                body.lineTo(9.7f,16);
                body.lineTo(13,23);
                body.quadTo(13.4f,24,12.4f,24.4f);
                body.lineTo(10,25.5f);
                body.quadTo(9,26,8.6f,25);
                body.lineTo(5.4f,18);
                body.lineTo(1,22.3f);
                body.quadTo(0,23,0,21.7f);
                body.close();
                detail.moveTo(5.4f,18);
                detail.lineTo(6,15);
                detail.lineTo(11,25);
                detail.lineTo(9.6f,25.5f);
                detail.close();
                break;
            case 2:
                centerX=centerY=0;
                base=0xff8ac7ff;accent=0xff327aff;
                body.setFillType(Path.FillType.EVEN_ODD);
                body.addCircle(0,0,11,Path.Direction.CW);
                body.addCircle(0,0,8.5f,Path.Direction.CW);
                body.addCircle(0,0,2.1f,Path.Direction.CW);
                detail.addCircle(0,0,2.1f,Path.Direction.CW);
                break;
            default:
                centerX=10;centerY=11;
                base=0xff59ffca;accent=0xff00b893;
                body.moveTo(0,0);
                body.lineTo(21,11);
                body.quadTo(23,12.2f,20.6f,13);
                body.lineTo(12,15);
                body.lineTo(8,23);
                body.quadTo(6.8f,25,6,22.5f);
                body.close();
                detail.moveTo(1.6f,2);
                detail.lineTo(12,15);
                detail.lineTo(8,23);
                detail.quadTo(6.8f,25,6,22.5f);
                detail.close();
        }
    }
}
