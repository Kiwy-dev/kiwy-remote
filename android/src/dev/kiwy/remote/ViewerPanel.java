package dev.kiwy.remote;

import android.app.Activity;
import android.content.SharedPreferences;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.content.res.ColorStateList;
import android.os.Build;
import android.view.*;
import android.widget.*;
import java.util.List;

/** Full-size stage with an edge tab. All commands remain behind PairingViewer's live permission gate. */
final class ViewerPanel extends FrameLayout {
    private final Activity app;
    private final PairingViewer viewer;
    private final KiwyTheme theme;
    private final SharedPreferences prefs;
    private final String platform;
    private final Runnable exit,save,file;
    private final FrameLayout handle;
    private final LinearLayout panel,items;
    private final ScrollView scroll;
    private final TextView badge;
    private final View shade;
    private final Button close;
    private final Runnable hide=this::collapse;
    private final Runnable dismissBadge;
    private boolean granted,saved,more;
    private float downX;

    ViewerPanel(Activity app,PairingViewer viewer,String platform,Runnable exit,Runnable save,boolean saved,Runnable file){
        super(app);
        this.app=app;this.viewer=viewer;this.platform=platform;
        this.exit=exit;this.save=save;this.saved=saved;this.file=file;
        theme=new KiwyTheme(app);
        prefs=app.getSharedPreferences("kiwy",Activity.MODE_PRIVATE);
        setMotionEventSplittingEnabled(false);
        setBackgroundColor(0xff101114);
        addView(viewer.view(),-1,-1);

        badge=label("",14,theme.ink,false);
        badge.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        badge.setAccessibilityLiveRegion(ACCESSIBILITY_LIVE_REGION_POLITE);
        badge.setBackground(round(theme.card,14));
        badge.setPadding(dp(14),dp(7),dp(14),dp(7));badge.setVisibility(GONE);
        LayoutParams status=new LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL);
        status.setMargins(dp(16),0,dp(16),dp(14));addView(badge,status);
        dismissBadge=()->badge.setVisibility(GONE);

        handle=new FrameLayout(app);
        handle.setContentDescription("Abrir panel de controles");handle.setFocusable(true);
        handle.setOnClickListener(v->expand());
        ImageView grip=new ImageView(app);
        grip.setImageDrawable(new Glyph("next",theme.accent,dp(23)));
        GradientDrawable tab=round(theme.card,0);int r=dp(16);
        tab.setCornerRadii(new float[]{0,0,r,r,r,r,0,0});tab.setStroke(dp(1),theme.border);
        grip.setBackground(tab);grip.setAlpha(.88f);
        handle.addView(grip,new LayoutParams(dp(29),dp(66),Gravity.LEFT|Gravity.CENTER_VERTICAL));
        handle.setOnTouchListener((v,e)->{
            if(e.getActionMasked()==MotionEvent.ACTION_DOWN)downX=e.getX();
            if(e.getActionMasked()==MotionEvent.ACTION_UP && e.getX()-downX>dp(22)){
                v.setPressed(false);v.performClick();return true;
            }
            return false;
        });
        addView(handle,new LayoutParams(dp(48),dp(78),Gravity.LEFT|Gravity.CENTER_VERTICAL));

        shade=new View(app);shade.setBackgroundColor(0x60000000);
        shade.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        shade.setOnClickListener(v->collapse());shade.setVisibility(GONE);addView(shade,-1,-1);
        panel=new LinearLayout(app);panel.setOrientation(LinearLayout.VERTICAL);
        panel.setClickable(true);panel.setPadding(dp(10),0,dp(10),dp(8));
        panel.setBackground(round(theme.card,16));panel.setElevation(dp(6));
        panel.setVisibility(GONE);panel.setAccessibilityPaneTitle("Controles de la sesión");
        LayoutParams place=new LayoutParams(dp(316),-1,Gravity.LEFT|Gravity.CENTER_VERTICAL);
        place.setMargins(dp(6),dp(5),dp(6),dp(5));addView(panel,place);

        LinearLayout header=row();
        String name="macos".equals(platform)?"macOS":"windows".equals(platform)?"Windows":"android".equals(platform)?"Android":"Sesión";
        TextView heading=label(name,19,theme.ink,true);heading.setAccessibilityHeading(true);
        heading.setPadding(dp(6),0,dp(4),0);weight(header,heading);
        close=button("Ocultar panel","close",this::collapse);
        close.setText("");close.setContentDescription("Ocultar panel");
        close.setCompoundDrawablePadding(0);close.setPadding(dp(14),0,dp(14),0);
        close.setBackground(ripple(theme.card));
        header.addView(close,dp(48),dp(48));panel.addView(header,-1,-2);
        scroll=new ScrollView(app);scroll.setOverScrollMode(OVER_SCROLL_IF_CONTENT_SCROLLS);
        items=new LinearLayout(app);items.setOrientation(LinearLayout.VERTICAL);
        items.setPadding(0,0,0,dp(6));scroll.addView(items);
        panel.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
        Button disconnect=button("Cerrar conexión","exit",exit);
        disconnect.setTextColor(theme.onAccent);disconnect.setBackground(ripple(theme.accent));
        disconnect.setCompoundDrawables(new Glyph("exit",theme.onAccent,dp(20)),null,null,null);
        panel.addView(disconnect,-1,-2);
        viewer.stage.changed=open->{if(expanded())render();};
    }
    private int dp(int n){return Math.round(n*getResources().getDisplayMetrics().density);}
    private GradientDrawable round(int color,int radius){
        GradientDrawable bg=new GradientDrawable();bg.setColor(color);bg.setCornerRadius(dp(radius));return bg;
    }
    private RippleDrawable ripple(int color){
        return new RippleDrawable(ColorStateList.valueOf(theme.dark?0x33ffffff:0x29000000),round(color,12),null);
    }
    private TextView label(String title,int size,int color,boolean bold){
        TextView t=new TextView(app);t.setText(title);t.setTextSize(size);t.setTextColor(color);
        if(bold)t.setTypeface(Typeface.DEFAULT_BOLD);return t;
    }
    private LinearLayout row(){
        LinearLayout v=new LinearLayout(app);v.setOrientation(LinearLayout.HORIZONTAL);v.setGravity(Gravity.CENTER_VERTICAL);return v;
    }
    private void weight(LinearLayout row,View child){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(0,-2,1);if(row.getChildCount()>0)p.leftMargin=dp(6);
        row.addView(child,p);
    }
    private void add(View v){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.topMargin=dp(6);items.addView(v,p);
    }
    private Button button(String title,String glyph,Runnable action){
        Button b=new Button(app);b.setAllCaps(false);b.setText(title);b.setTextSize(15);
        b.setTextColor(theme.ink);b.setMinHeight(dp(48));b.setMinWidth(0);
        b.setGravity(Gravity.CENTER);b.setPadding(dp(10),dp(6),dp(10),dp(6));
        b.setCompoundDrawablePadding(dp(5));b.setBackground(ripple(theme.secondary));
        if(glyph!=null)b.setCompoundDrawables(new Glyph(glyph,theme.accent,dp(20)),null,null,null);
        b.setOnClickListener(v->{if(isAttachedToWindow() && expanded())action.run();});return b;
    }
    private void command(Runnable run){if(granted){collapse();run.run();}}
    private Button key(Shortcut item){
        String title=item.title+(item.combo.isEmpty()?"":"\n"+item.combo);
        Button b=button(title,null,()->command(()->viewer.key(item.code,item.mods)));
        b.setTextSize(14);b.setTextColor(theme.accent);b.setContentDescription(title.replace('\n',' '));return b;
    }
    private void render(){
        items.removeAllViews();
        boolean phone="android".equals(platform);
        if(granted){
            LinearLayout first=row();
            if(!phone)weight(first,button(viewer.stage.keyboard?"Ocultar teclado":"Teclado","keyboard",
                ()->command(viewer.stage::toggleKeyboard)));
            weight(first,button("Puntero y zoom","settings",()->command(viewer.stage::showControls)));add(first);
            if(phone){
                add(label("Un toque pulsa donde está el cursor. Mantén y arrastra para deslizar. Usa dos dedos para desplazarte.",14,theme.muted,false));
                LinearLayout gestures=row();
                weight(gestures,button("Tocar",null,()->command(viewer.stage::tapHere)));
                weight(gestures,button("Ajustar zoom",null,()->command(viewer.stage::resetZoom)));add(gestures);
            }else{
                boolean mac="macos".equals(platform);
                List<Shortcut> keys=more?Shortcut.compatible(platform):Shortcut.remote(platform,
                    prefs.getStringSet(Shortcut.preference(mac),null));
                boolean single=getResources().getConfiguration().fontScale>1.25f || getWidth()<dp(300);
                for(int i=0;i<keys.size();){
                    LinearLayout line=row();weight(line,key(keys.get(i++)));
                    if(!single && i<keys.size())weight(line,key(keys.get(i++)));
                    add(line);
                }
                add(button(more?"Mis atajos":"Todos los atajos","more",()->{more=!more;render();scroll.scrollTo(0,0);}));
            }
        }else add(label("Solo video · Los controles se habilitan cuando el otro equipo da permiso.",14,theme.muted,false));
        if(save!=null)add(button(saved?"Guardar miniatura":"Guardar equipo",saved?"screen":"star",()->{collapse();save.run();}));
        if(file!=null)add(button("Enviar archivos","send",()->{collapse();file.run();}));
        if(granted)add(button("Volver a solo video","screen",()->command(viewer::disableControl)));
    }
    @Override protected void onMeasure(int width,int height){
        LayoutParams p=(LayoutParams)panel.getLayoutParams();
        p.width=Math.min(dp(316),Math.max(1,MeasureSpec.getSize(width)-dp(12)));
        super.onMeasure(width,height);
    }
    void saved(){saved=true;if(expanded())render();}
    void controls(boolean enabled){
        granted=enabled;
        if(expanded()){blockStage();render();}
    }
    void status(String message){
        badge.removeCallbacks(dismissBadge);badge.setText(message);
        badge.setVisibility(message.isEmpty()?GONE:VISIBLE);
        badge.postDelayed(dismissBadge,3200);
    }
    private void blockStage(){
        viewer.stage.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        viewer.stage.setFocusable(false);
    }
    boolean expanded(){return panel.getVisibility()==VISIBLE;}
    private void expand(){
        viewer.release();blockStage();more=false;render();
        handle.setVisibility(GONE);shade.setVisibility(VISIBLE);
        panel.setVisibility(VISIBLE);panel.setTranslationX(-dp(90));panel.setAlpha(.3f);
        panel.animate().alpha(1f).translationX(0).setDuration(155).start();
        scroll.scrollTo(0,0);close.requestFocus();schedule();
    }
    void collapse(){
        if(!expanded())return;
        removeCallbacks(hide);panel.animate().cancel();
        panel.setVisibility(GONE);shade.setVisibility(GONE);handle.setVisibility(VISIBLE);
        viewer.stage.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        viewer.stage.setFocusableInTouchMode(granted);viewer.stage.setFocusable(granted);
        if(granted)viewer.stage.requestFocus();else handle.requestFocus();
    }
    private void schedule(){
        removeCallbacks(hide);
        if(!isInTouchMode() || app.getSystemService(android.view.accessibility.AccessibilityManager.class).isEnabled()
            || prefs.getBoolean("panel.keep",false))return;
        postDelayed(hide,7000);
    }
    @Override public boolean dispatchTouchEvent(MotionEvent e){
        int a=e.getActionMasked();
        if(a==MotionEvent.ACTION_DOWN)removeCallbacks(hide);
        boolean used=super.dispatchTouchEvent(e);
        if(expanded() && (a==MotionEvent.ACTION_UP || a==MotionEvent.ACTION_CANCEL))schedule();
        return used;
    }
    @Override protected void onDetachedFromWindow(){
        removeCallbacks(hide);badge.removeCallbacks(dismissBadge);viewer.stage.changed=null;
        super.onDetachedFromWindow();
    }
    static WindowInsets insets(View root,WindowInsets in,ViewerPanel panel){
        boolean wide=panel!=null && panel.getVisibility()==VISIBLE;
        float density=root.getResources().getDisplayMetrics().density;
        int x=wide?0:Math.round(18*density),y=wide?0:Math.round(8*density);
        if(Build.VERSION.SDK_INT>=30){
            android.graphics.Insets edge=in.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.displayCutout()|WindowInsets.Type.ime());
            root.setPadding(x+edge.left,y+edge.top,x+edge.right,y+edge.bottom);
            if(wide)panel.viewer.stage.ime(in.isVisible(WindowInsets.Type.ime()));
        }else{
            root.setPadding(x+in.getSystemWindowInsetLeft(),y+in.getSystemWindowInsetTop(),
                x+in.getSystemWindowInsetRight(),y+in.getSystemWindowInsetBottom());
            if(wide)panel.viewer.stage.ime(in.getSystemWindowInsetBottom()>100*density);
        }
        return in;
    }
    static void immersive(View root,boolean hide){
        if(Build.VERSION.SDK_INT>=30){
            WindowInsetsController c=root.getWindowInsetsController();
            if(c!=null){
                if(hide){
                    c.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                    c.hide(WindowInsets.Type.systemBars());
                }else c.show(WindowInsets.Type.systemBars());
            }
        }else root.setSystemUiVisibility(hide?SYSTEM_UI_FLAG_IMMERSIVE_STICKY|SYSTEM_UI_FLAG_FULLSCREEN|
            SYSTEM_UI_FLAG_HIDE_NAVIGATION:SYSTEM_UI_FLAG_VISIBLE);
        root.requestApplyInsets();
    }
}
