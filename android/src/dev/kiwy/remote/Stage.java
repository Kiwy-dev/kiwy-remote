package dev.kiwy.remote;

import android.widget.TextView;
import android.graphics.*;
import android.text.InputType;
import android.view.*;
import android.view.inputmethod.*;
import android.widget.FrameLayout;
import java.util.function.Consumer;

final class Stage extends FrameLayout {
    interface Endpoint extends Trackpad.Output {void key(String code,int mods);void text(String value);}
    private final Endpoint viewer;
    private final View screen;
    private final Trackpad pad;
    private final float density;
    private int vw,vh;
    private float zoom=1,fitScale=1;
    private final Pinch pinch=new Pinch();
    private final float slop;
    private boolean multiple;
    private final TextView level;
    private final Runnable hideLevel;
    private float lastFocusX,lastFocusY;
    private final PointerLayer cursor;
    private final Runnable hold=()->beginDrag();
    boolean keyboard;
    private boolean passwordMode;
    Consumer<Boolean> changed;
    Stage(MainActivity context,Endpoint owner,View display){
        super(context);viewer=owner;screen=display;
        density=getResources().getDisplayMetrics().density;
        slop=ViewConfiguration.get(context).getScaledTouchSlop();
        pad=new Trackpad(owner,slop);
        setBackgroundColor(0xff071519);setFocusableInTouchMode(true);
        setImportantForAutofill(IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        screen.setClickable(false);
        screen.setPivotX(0);screen.setPivotY(0);
        addView(screen,new FrameLayout.LayoutParams(1,1,Gravity.TOP|Gravity.LEFT));
        level=new TextView(context);
        level.setTextSize(15);level.setTextColor(Color.WHITE);level.setGravity(Gravity.CENTER);
        android.graphics.drawable.GradientDrawable background=new android.graphics.drawable.GradientDrawable();
        background.setColor(0xdf102e37);background.setCornerRadius(18*density);level.setBackground(background);
        LayoutParams badge=new LayoutParams(Math.round(76*density),Math.round(36*density),Gravity.TOP|Gravity.CENTER_HORIZONTAL);
        badge.topMargin=Math.round(10*density);
        level.setVisibility(INVISIBLE);addView(level,badge);
        hideLevel=()->level.setVisibility(INVISIBLE);
        cursor=new PointerLayer(context,context.cursorStyle(),false);
        addView(cursor,new FrameLayout.LayoutParams(-1,-1));
    }
    private void locate(){
        if(vw>0 && vh>0)cursor.locate(screen.getTranslationX()+pad.x*vw*fitScale*zoom,
                screen.getTranslationY()+pad.y*vh*fitScale*zoom,pad.dragging());
    }
    @Override protected void onConfigurationChanged(android.content.res.Configuration config){
        super.onConfigurationChanged(config);
        removeCallbacks(hold);pad.cancel();multiple=false;
        post(this::fit);
    }
    void videoSize(int width,int height){vw=width;vh=height;fit();}
    @Override protected void onSizeChanged(int w,int h,int oldW,int oldH){super.onSizeChanged(w,h,oldW,oldH);fit();}
    private void scale(float target,float x,float y){
        float next=Pinch.clamp(target);
        float ratio=next/zoom;zoom=next;
        screen.setScaleX(fitScale*next);screen.setScaleY(fitScale*next);
        // Keep the same desktop point between the two fingertips.
        float left=Pinch.anchor(lastFocusX,screen.getX(),ratio,x-lastFocusX,getWidth(),vw*fitScale*next);
        float top=Pinch.anchor(lastFocusY,screen.getY(),ratio,y-lastFocusY,getHeight(),vh*fitScale*next);
        screen.setTranslationX(left);
        screen.setTranslationY(top);
        lastFocusX=x;lastFocusY=y;
        level.setText(Math.round(next*100)+" %");level.setVisibility(VISIBLE);
        level.removeCallbacks(hideLevel);level.postDelayed(hideLevel,750);
        locate();
    }
    private void fit(){
        if(vw<=0 || vh<=0 || getWidth()<=0 || getHeight()<=0)return;
        // Keep the surface at decoded resolution. A smaller surface would discard
        // Retina pixels before the compositor can show them during a pinch.
        fitScale=Math.min((float)getWidth()/vw,(float)getHeight()/vh);
        LayoutParams p=(LayoutParams)screen.getLayoutParams();
        if(p.width!=vw || p.height!=vh){
            p.width=vw;p.height=vh;screen.setLayoutParams(p);
        }
        screen.setScaleX(fitScale*zoom);screen.setScaleY(fitScale*zoom);
        screen.setTranslationX(Trackpad.offset(getWidth(),Math.round(vw*fitScale*zoom),pad.x));
        screen.setTranslationY(Trackpad.offset(getHeight(),Math.round(vh*fitScale*zoom),pad.y));
        locate();
    }
    void stop(){level.removeCallbacks(hideLevel);removeCallbacks(hold);pad.cancel();hideKeyboard();}
    private void beginDrag(){pad.hold();if(pad.dragging()){performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);locate();}}
    @Override public boolean onInterceptTouchEvent(MotionEvent e){return true;}
    @Override public boolean onTouchEvent(MotionEvent e){
        if(vw<=0)return true;
        int count=e.getPointerCount(),a=e.getActionMasked();
        float x=e.getX(),y=e.getY();
        float span=0;
        if(count==2){
            span=(float)Math.hypot(x-e.getX(1),y-e.getY(1));
            x=(x+e.getX(1))*.5f;y=(y+e.getY(1))*.5f;
        }
        if(a!=MotionEvent.ACTION_MOVE)removeCallbacks(hold);
        if(count>2 || a==MotionEvent.ACTION_CANCEL){multiple=true;pad.cancel();locate();return true;}
        if(a==MotionEvent.ACTION_DOWN){
            multiple=false;pad.down(x,y,e.getEventTime());postDelayed(hold,450);
        }else if(a==MotionEvent.ACTION_POINTER_DOWN){
            multiple=true;lastFocusX=x;lastFocusY=y;pad.second(x,y);pinch.start(span,x,y,zoom);
        }else if(a==MotionEvent.ACTION_UP || a==MotionEvent.ACTION_POINTER_UP){
            if(!multiple || count==2){
                int button=pad.up(e.getEventTime());
                if(button>=0)cursor.click(button==2);
            }
            if(count==2 && pinch.mode==Pinch.Mode.ZOOM){
                if(zoom<1.04f)scale(1,lastFocusX,lastFocusY);
                float w=vw*fitScale*zoom,h=vh*fitScale*zoom;
                // If the pinch moved the cursor outside the viewport, rebase it locally.
                // Never send input to the host just because the user zoomed.
                pad.rebase(screen.getTranslationX(),screen.getTranslationY(),w,h,getWidth(),getHeight());
            }
        }else if(a==MotionEvent.ACTION_MOVE){
            if(count==2){
                Pinch.Mode mode=pinch.move(span,x,y,slop);
                if(mode==Pinch.Mode.PENDING)return true;
                if(mode==Pinch.Mode.ZOOM){pad.cancel();scale(pinch.scale(span),x,y);return true;}
            }else if(multiple)return true;
            float oldX=pad.x,oldY=pad.y;
            pad.move(x,y,vw*fitScale*zoom,vh*fitScale*zoom,density);
            if(oldX!=pad.x || oldY!=pad.y)follow();
        }
        locate();return true;
    }
    private void follow(){
        float w=vw*fitScale*zoom,h=vh*fitScale*zoom;
        float left=screen.getX(),top=screen.getY();
        float dx=left+w*pad.x,dy=top+h*pad.y;
        float edge=Math.min(36*density,Math.min(getWidth(),getHeight())*.25f);
        left+=Math.max(edge,Math.min(getWidth()-edge,dx))-dx;
        top+=Math.max(edge,Math.min(getHeight()-edge,dy))-dy;
        screen.setTranslationX(Pinch.anchor(0,left,1,getWidth(),w));
        screen.setTranslationY(Pinch.anchor(0,top,1,getHeight(),h));
    }

    void ime(boolean showing){
        if(!showing && keyboard)passwordMode=false;
        if(keyboard==showing)return;
        keyboard=showing;if(changed!=null)changed.accept(showing);
    }
    void passwordKeyboard(){
        passwordMode=true;
        requestFocus();
        InputMethodManager manager=getContext().getSystemService(InputMethodManager.class);
        manager.restartInput(this);
        manager.showSoftInput(this,InputMethodManager.SHOW_IMPLICIT);
    }
    void hideKeyboard(){
        passwordMode=false;
        getContext().getSystemService(InputMethodManager.class).hideSoftInputFromWindow(getWindowToken(),0);
        ime(false);
    }
    void toggleKeyboard(){
        if(keyboard){hideKeyboard();return;}
        passwordMode=false;
        requestFocus();
        getContext().getSystemService(InputMethodManager.class).restartInput(this);
        post(()->getContext().getSystemService(InputMethodManager.class).showSoftInput(this,InputMethodManager.SHOW_IMPLICIT));
    }
    @Override public boolean onCheckIsTextEditor(){return true;}
    @Override public InputConnection onCreateInputConnection(EditorInfo info){
        final boolean secure=passwordMode;
        info.inputType=InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS|
            (secure?InputType.TYPE_TEXT_VARIATION_PASSWORD:InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD);
        info.imeOptions=EditorInfo.IME_FLAG_NO_EXTRACT_UI|EditorInfo.IME_FLAG_NO_FULLSCREEN|EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING|(secure?EditorInfo.IME_ACTION_DONE:EditorInfo.IME_ACTION_NONE);
        info.initialSelStart=info.initialSelEnd=0;
        return new BaseInputConnection(this,false){
            String composed="";
            private void enter(){
                viewer.key("Enter",0);
                if(secure)hideKeyboard();
            }
            @Override public boolean setComposingText(CharSequence value,int cursor){composed=value.toString();return true;}
            @Override public boolean finishComposingText(){
                if(!composed.isEmpty()){viewer.text(composed);composed="";}
                return true;
            }
            @Override public boolean commitText(CharSequence value,int cursor){composed="";if(secure && "\n".contentEquals(value))enter();else viewer.text(value.toString());return true;}
            @Override public boolean deleteSurroundingText(int before,int after){
                for(int i=0;i<Math.min(before,64);i++)viewer.key("Backspace",0);
                for(int i=0;i<Math.min(after,64);i++)viewer.key("Delete",0);
                return true;
            }
            @Override public boolean deleteSurroundingTextInCodePoints(int b,int a){return deleteSurroundingText(b,a);}
            @Override public boolean performEditorAction(int action){enter();return true;}
            @Override public boolean sendKeyEvent(KeyEvent e){
                if(e.getAction()!=KeyEvent.ACTION_DOWN)return true;
                switch(e.getKeyCode()){
                    case KeyEvent.KEYCODE_ENTER:enter();break;
                    case KeyEvent.KEYCODE_DEL:viewer.key("Backspace",0);break;
                    case KeyEvent.KEYCODE_TAB:viewer.key("Tab",0);break;
                    case KeyEvent.KEYCODE_DPAD_LEFT:viewer.key("ArrowLeft",0);break;
                    case KeyEvent.KEYCODE_DPAD_RIGHT:viewer.key("ArrowRight",0);break;
                    default:if(e.getUnicodeChar()>0)viewer.text(new String(Character.toChars(e.getUnicodeChar())));
                }
                return true;
            }
        };
    }
}
