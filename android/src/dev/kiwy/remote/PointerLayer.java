package dev.kiwy.remote;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.*;
import android.view.View;
import android.view.animation.LinearInterpolator;

/** Coordinates update immediately. Only the silhouette around the hotspot is animated. */
final class PointerLayer extends View {
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final PointerDesign art;
    private final ValueAnimator animation=ValueAnimator.ofFloat(0,1);
    private final float[] pose={1,1,0,0},offset=new float[4];
    private final boolean preview;
    private PointerMotion motion;
    private float x,y;
    private boolean dragging,ready;

    PointerLayer(Context context,int style,boolean preview){
        super(context);this.preview=preview;
        art=new PointerDesign(style);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        setClickable(false);paint.setStrokeJoin(Paint.Join.ROUND);
        animation.setInterpolator(new LinearInterpolator());
        animation.addUpdateListener(a->{
            float ms=a.getAnimatedFraction()*motion.duration;
            motion.sample(ms,pose);
            // During a double click or short hold, start exactly at the current pose.
            float fade=Math.max(0,1-ms/35);
            for(int j=0;j<4;j++)pose[j]+=offset[j]*fade*fade;
            invalidate();
        });
    }
    private void play(PointerMotion next){
        animation.cancel();
        motion=next;
        motion.sample(0,offset);
        for(int j=0;j<4;j++)offset[j]=pose[j]-offset[j];
        if(!ValueAnimator.areAnimatorsEnabled()){
            motion.sample(motion.duration,pose);invalidate();return;
        }
        animation.setDuration(motion.duration);animation.start();
    }
    void click(boolean secondary){play(secondary?PointerMotion.SECONDARY:PointerMotion.TAP);}
    void locate(float x,float y,boolean dragging){
        this.x=x;this.y=y;ready=true;
        if(this.dragging!=dragging){
            this.dragging=dragging;play(dragging?PointerMotion.GRAB:PointerMotion.RELEASE);
        }
        invalidate();
    }
    @Override protected void onDetachedFromWindow(){
        animation.cancel();super.onDetachedFromWindow();
    }
    private void outline(Canvas c,int color,float width){
        paint.setColor(color);paint.setStrokeWidth(width);c.drawPath(art.body,paint);
    }
    @Override protected void onDraw(Canvas canvas){
        if(!ready && !preview)return;
        float d=getResources().getDisplayMetrics().density;
        float cx=preview?getWidth()*.5f-11*d:Math.max(0,Math.min(getWidth()-1,x));
        float cy=preview?getHeight()*.5f-13*d:Math.max(0,Math.min(getHeight()-1,y));
        canvas.save();canvas.translate(cx,cy);
        canvas.scale(!preview && cx>getWidth()-29*d?-d:d,!preview && cy>getHeight()-33*d?-d:d);
        canvas.rotate(pose[2]);canvas.scale(pose[0],pose[1]);
        paint.setStyle(Paint.Style.STROKE);
        outline(canvas,0xfff4ffff,4.5f);outline(canvas,0xff071927,3.2f);
        paint.setStyle(Paint.Style.FILL);
        paint.setColor(art.base);canvas.drawPath(art.body,paint);
        paint.setColor(art.accent);canvas.drawPath(art.fold,paint);
        paint.setColor(art.shine);canvas.drawPath(art.glint,paint);
        if(pose[3]>0){
            paint.setColor(Color.WHITE);paint.setAlpha(Math.min(180,Math.round(155*pose[3])));
            canvas.drawPath(art.body,paint);
        }
        canvas.restore();
    }
}
