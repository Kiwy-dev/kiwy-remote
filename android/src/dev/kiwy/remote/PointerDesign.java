package dev.kiwy.remote;

import android.graphics.Path;

/** Kiwy Remote vector shapes. Gemini artwork adapted to Android Canvas, in dp from the tip. */
final class PointerDesign {
    static final String[] LABELS={"Dardo","Pluma","Aero"};
    final Path body=new Path(),fold=new Path(),glint=new Path();
    final int base,accent,shine;
    PointerDesign(int style){
        switch(style){
            default:
                base=0xff00e699;
                body.moveTo(0,0);
                body.lineTo(20,12);
                body.quadTo(22,13,21,15);
                body.lineTo(17,18);
                body.lineTo(12,16);
                body.lineTo(7,25);
                body.quadTo(5,27,4,25);
                body.lineTo(1,14);
                body.quadTo(0,7,0,0);
                body.close();
                accent=0xff049669;
                fold.moveTo(0,0);
                fold.lineTo(20,12);
                fold.quadTo(22,13,21,15);
                fold.lineTo(17,18);
                fold.lineTo(12,16);
                fold.close();
                shine=0xffe6fffa;
                glint.moveTo(2,3);
                glint.lineTo(18,12);
                glint.lineTo(16,14);
                glint.lineTo(2,5);
                glint.close();
                break;
            case 1:
                base=0xfff4ffff;
                body.moveTo(0,0);
                body.cubicTo(8,2,17,6,22,13);
                body.quadTo(23,15,20,16);
                body.quadTo(15,17,14,18);
                body.lineTo(12,25);
                body.quadTo(11,27,9,27);
                body.quadTo(7,27,7,25);
                body.lineTo(6,19);
                body.quadTo(3,12,0,0);
                body.close();
                accent=0xff047857;
                fold.moveTo(0,0);
                fold.cubicTo(8,2,17,6,22,13);
                fold.quadTo(23,15,20,16);
                fold.quadTo(15,17,14,18);
                fold.lineTo(12,25);
                fold.quadTo(11,27,9,27);
                fold.lineTo(9,18);
                fold.close();
                shine=0xff4beec5;
                glint.moveTo(2,2);
                glint.cubicTo(5,4,11,6,15,10);
                glint.lineTo(10,9);
                glint.cubicTo(6,7,4,5,2,2);
                glint.close();
                break;
            case 2:
                base=0xff00f5a0;
                body.moveTo(0,0);
                body.cubicTo(6,1,16,6,22,14);
                body.quadTo(23,16,20,17);
                body.lineTo(14,17);
                body.lineTo(12,23);
                body.quadTo(11,24,10,23);
                body.lineTo(9,18);
                body.lineTo(5,25);
                body.quadTo(3,26,3,24);
                body.cubicTo(2,16,1,8,0,0);
                body.close();
                accent=0xff00b377;
                fold.moveTo(0,0);
                fold.lineTo(12,23);
                fold.quadTo(11,24,10,23);
                fold.lineTo(9,18);
                fold.lineTo(5,25);
                fold.quadTo(3,26,3,24);
                fold.cubicTo(2,16,1,8,0,0);
                fold.close();
                shine=0xffffffff;
                glint.moveTo(2,2);
                glint.lineTo(19,13);
                glint.lineTo(15,15);
                glint.lineTo(2,4);
                glint.close();
                break;
        }
    }
}
