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
    boolean keyboard,touchOnly;
    private boolean passwordMode;
    Consumer<Boolean> changed;
    private boolean enabled=true,inputBlocked;
    private boolean activeInput(){return enabled && !inputBlocked;}
    Stage(MainActivity context,Endpoint owner,View display){this(context,owner,display,context.cursorStyle());}
    Stage(android.app.Activity context,Endpoint owner,View display,int style){
        super(context);viewer=owner;screen=display;
        density=getResources().getDisplayMetrics().density;
        slop=ViewConfiguration.get(context).getScaledTouchSlop();
        pad=new Trackpad(owner,slop);
        setBackgroundColor(0xff101114);setFocusableInTouchMode(true);
        setImportantForAutofill(IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        setContentDescription(summary());
        screen.setClickable(false);
        screen.setPivotX(0);screen.setPivotY(0);
        addView(screen,new FrameLayout.LayoutParams(1,1,Gravity.TOP|Gravity.LEFT));
        level=new TextView(context);
        level.setTextSize(15);level.setTextColor(Color.WHITE);level.setGravity(Gravity.CENTER);
        android.graphics.drawable.GradientDrawable background=new android.graphics.drawable.GradientDrawable();
        background.setColor(0xef101114);background.setCornerRadius(18*density);level.setBackground(background);
        LayoutParams badge=new LayoutParams(Math.round(76*density),Math.round(36*density),Gravity.TOP|Gravity.CENTER_HORIZONTAL);
        badge.topMargin=Math.round(10*density);
        level.setVisibility(INVISIBLE);addView(level,badge);
        hideLevel=()->level.setVisibility(INVISIBLE);
        cursor=new PointerLayer(context,style,false);
        addView(cursor,new FrameLayout.LayoutParams(-1,-1));
    }
    void cancelGesture(){removeCallbacks(hold);pad.cancel();multiple=true;locate();}
    void blockInput(boolean block){
        if(inputBlocked==block)return;
        inputBlocked=block;
        boolean allow=activeInput();
        if(!allow){cancelGesture();if(isAttachedToWindow())hideKeyboard();}
        setImportantForAccessibility(block?IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS:IMPORTANT_FOR_ACCESSIBILITY_YES);
        setFocusableInTouchMode(allow);setFocusable(allow);
        if(allow)requestFocus();
    }
    void control(boolean active){
        enabled=active;
        boolean allow=activeInput();
        if(!allow){cancelGesture();if(isAttachedToWindow())hideKeyboard();}
        cursor.setVisibility(active?VISIBLE:INVISIBLE);
        setFocusableInTouchMode(allow);setFocusable(allow);
        setContentDescription(active?summary():"Asistencia remota · Solo video");
        if(allow)requestFocus();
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
        if(!activeInput() || vw<=0)return true;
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
            multiple=false;pad.down(x,y,e.getEventTime());postDelayed(hold,ViewConfiguration.getLongPressTimeout());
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

    private static final int ACTION_BASE=0x01020000;
    private boolean precise;
    private String[] controls(){
        String[] labels={touchOnly?"Tocar":"Clic","Clic derecho",pad.dragging()?"Soltar objeto":"Iniciar arrastre",
            "Mover arriba","Mover abajo","Mover a la izquierda","Mover a la derecha",
            "Desplazar arriba","Desplazar abajo","Desplazar a la izquierda","Desplazar a la derecha",
            "Ampliar","Reducir","Ajustar al 100 %",precise?"Usar pasos normales":"Usar pasos pequeños"};
        if(!touchOnly)return labels;
        labels[1]=labels[0];
        return java.util.Arrays.copyOfRange(labels,1,labels.length);
    }
    void tapHere(){if(touchOnly)command(0);}
    void resetZoom(){command(touchOnly?12:13);}
    void showControls(){
        if(!activeInput())return;
        String[] labels=controls();
        android.app.AlertDialog dialog=new android.app.AlertDialog.Builder(getContext())
            .setTitle("Puntero y zoom").setItems(labels,null).setPositiveButton("Cerrar",null).create();
        dialog.show();
        android.widget.ListView list=dialog.getListView();
        list.setOnItemClickListener((parent,item,index,id)->{
            command(index);
            String label=controls()[index];
            if(!labels[index].equals(label)){
                labels[index]=label;
                ((android.widget.BaseAdapter)list.getAdapter()).notifyDataSetChanged();
            }
            list.announceForAccessibility(summary());
        });
    }
    private String summary(){
        return "Escritorio remoto. Zoom "+Math.round(zoom*100)+" %. Puntero al "+
            Math.round(pad.x*100)+" % horizontal y "+Math.round(pad.y*100)+" % vertical. "+
            (pad.dragging()?"Arrastrando. ":"")+(precise?"Paso pequeño. ":"");
    }
    private void command(int i){
        if(!activeInput())return;
        if(vw<=0 || vh<=0){announceForAccessibility("Espera a que aparezca el escritorio.");return;}
        float dx=precise?1f/vw:.025f,dy=precise?1f/vh:.025f;
        if(touchOnly && i>0)i++;
        switch(i){
            case 0:case 1:pad.click(i==0?0:2);cursor.click(i==1);break;
            case 2:pad.toggleDrag();break;
            case 3:pad.step(0,-dy);break;
            case 4:pad.step(0,dy);break;
            case 5:pad.step(-dx,0);break;
            case 6:pad.step(dx,0);break;
            case 7:viewer.wheel(0,-40,pad.x,pad.y);break;
            case 8:viewer.wheel(0,40,pad.x,pad.y);break;
            case 9:viewer.wheel(-40,0,pad.x,pad.y);break;
            case 10:viewer.wheel(40,0,pad.x,pad.y);break;
            case 11:case 12:case 13:
                lastFocusX=screen.getTranslationX()+pad.x*vw*fitScale*zoom;
                lastFocusY=screen.getTranslationY()+pad.y*vh*fitScale*zoom;
                scale(i==13?1:zoom+(i==11?.25f:-.25f),lastFocusX,lastFocusY);
                break;
            case 14:precise=!precise;break;
        }
        follow();locate();setContentDescription(summary());
    }
    @Override public void onInitializeAccessibilityNodeInfo(android.view.accessibility.AccessibilityNodeInfo node){
        super.onInitializeAccessibilityNodeInfo(node);
        if(!activeInput())return;
        String[] labels=controls();
        for(int i=0;i<labels.length;i++)
            node.addAction(new android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(ACTION_BASE+i,labels[i]));
    }
    @Override public boolean performAccessibilityAction(int action,android.os.Bundle arguments){
        int index=action-ACTION_BASE;
        if(activeInput() && index>=0 && index<controls().length){command(index);announceForAccessibility(summary());return true;}
        return super.performAccessibilityAction(action,arguments);
    }
    // Keep Tab and Back available to Android. Remote Tab is also in the command menu.
    @Override public boolean onKeyDown(int code,KeyEvent event){
        if(!activeInput() || code==KeyEvent.KEYCODE_TAB || code==KeyEvent.KEYCODE_BACK)return super.onKeyDown(code,event);
        if(code==KeyEvent.KEYCODE_ESCAPE && event.isCtrlPressed() && event.isAltPressed()){
            if(event.getRepeatCount()==0)showControls();
            return true;
        }
        if(touchOnly){
            switch(code){
                case KeyEvent.KEYCODE_DPAD_UP:command(2);return true;
                case KeyEvent.KEYCODE_DPAD_DOWN:command(3);return true;
                case KeyEvent.KEYCODE_DPAD_LEFT:command(4);return true;
                case KeyEvent.KEYCODE_DPAD_RIGHT:command(5);return true;
                case KeyEvent.KEYCODE_ENTER:case KeyEvent.KEYCODE_DPAD_CENTER:
                    if(event.getRepeatCount()==0)command(0);
                    return true;
                default:return super.onKeyDown(code,event);
            }
        }
        String key=null;
        switch(code){
            case KeyEvent.KEYCODE_ESCAPE:key="Escape";break;
            case KeyEvent.KEYCODE_ENTER:case KeyEvent.KEYCODE_NUMPAD_ENTER:key="Enter";break;
            case KeyEvent.KEYCODE_DEL:key="Backspace";break;
            case KeyEvent.KEYCODE_FORWARD_DEL:key="Delete";break;
            case KeyEvent.KEYCODE_DPAD_UP:key="ArrowUp";break;
            case KeyEvent.KEYCODE_DPAD_DOWN:key="ArrowDown";break;
            case KeyEvent.KEYCODE_DPAD_LEFT:key="ArrowLeft";break;
            case KeyEvent.KEYCODE_DPAD_RIGHT:key="ArrowRight";break;
            case KeyEvent.KEYCODE_PAGE_UP:key="PageUp";break;
            case KeyEvent.KEYCODE_PAGE_DOWN:key="PageDown";break;
            case KeyEvent.KEYCODE_MOVE_HOME:key="Home";break;
            case KeyEvent.KEYCODE_MOVE_END:key="End";break;
            case KeyEvent.KEYCODE_INSERT:key="Insert";break;
        }
        int mods=(event.isShiftPressed()?1:0)|(event.isCtrlPressed()?2:0)|
                 (event.isAltPressed()?4:0)|(event.isMetaPressed()?8:0);
        if(code>=KeyEvent.KEYCODE_F1 && code<=KeyEvent.KEYCODE_F12)key="F"+(code-KeyEvent.KEYCODE_F1+1);
        if((mods&10)!=0 && code>=KeyEvent.KEYCODE_A && code<=KeyEvent.KEYCODE_Z)
            key="Key"+(char)('A'+code-KeyEvent.KEYCODE_A);
        if(key!=null){viewer.key(key,mods);return true;}
        int value=event.getUnicodeChar();
        if(value>=32 && Character.isValidCodePoint(value)){viewer.text(new String(Character.toChars(value)));return true;}
        return super.onKeyDown(code,event);
    }

    void ime(boolean showing){
        if(!showing && keyboard)passwordMode=false;
        if(keyboard==showing)return;
        keyboard=showing;announceForAccessibility(showing?"Teclado abierto":"Teclado oculto");if(changed!=null)changed.accept(showing);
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
    @Override public boolean onCheckIsTextEditor(){return activeInput() && !touchOnly;}
    @Override public InputConnection onCreateInputConnection(EditorInfo info){
        if(!onCheckIsTextEditor())return null;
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
                    case KeyEvent.KEYCODE_DPAD_UP:viewer.key("ArrowUp",0);break;
                    case KeyEvent.KEYCODE_DPAD_DOWN:viewer.key("ArrowDown",0);break;
                    case KeyEvent.KEYCODE_DPAD_LEFT:viewer.key("ArrowLeft",0);break;
                    case KeyEvent.KEYCODE_DPAD_RIGHT:viewer.key("ArrowRight",0);break;
                    default:if(e.getUnicodeChar()>0)viewer.text(new String(Character.toChars(e.getUnicodeChar())));
                }
                return true;
            }
        };
    }
}
