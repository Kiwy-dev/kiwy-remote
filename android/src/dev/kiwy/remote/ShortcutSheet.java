package dev.kiwy.remote;

import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.view.*;
import android.widget.*;
import java.util.List;

/** A sibling of the trackpad. When collapsed only the edge tab handles touches. */
final class ShortcutSheet extends FrameLayout {
    private final MainActivity app;
    private final Viewer viewer;
    private final boolean supportsSas;
    private final View shade,handle;
    private final ScrollView drawer;
    private final TextView info;
    private final Button keyboard,sound;
    private final Runnable timeout=this::collapse;
    private final Runnable dim;
    private final int accent,panelColor,tileColor;

    ShortcutSheet(MainActivity app,Viewer viewer,boolean remoteUnlock){
        super(app);accent=app.theme.accent;panelColor=app.theme.card;tileColor=app.theme.secondary;
        this.app=app;this.viewer=viewer;this.supportsSas=remoteUnlock;
        setMotionEventSplittingEnabled(false);
        shade=new View(app);shade.setBackgroundColor(0x33000000);
        shade.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);shade.setFocusable(false);shade.setOnClickListener(v->collapse());addView(shade,-1,-1);
        drawer=new ScrollView(app);drawer.setBackground(app.shape(panelColor,21));
        drawer.setElevation(dp(6));drawer.setOverScrollMode(OVER_SCROLL_IF_CONTENT_SCROLLS);
        LayoutParams frame=new LayoutParams(dp(270),-2,Gravity.LEFT|Gravity.CENTER_VERTICAL);
        frame.setMargins(dp(8),dp(6),dp(8),dp(6));addView(drawer,frame);
        LinearLayout panel=app.stack(false);panel.setPadding(dp(12),dp(6),dp(12),dp(12));drawer.addView(panel);
        LinearLayout header=app.stack(true);
        app.fill(header,app.text("Atajos",17,app.theme.ink,true));
        header.addView(app.text(viewer.mac?"macOS":"Windows",13,accent,true));
        header.addView(app.icon("close","Ocultar atajos",app.theme.ink,this::collapse));
        app.add(panel,header,0);
        LinearLayout actions=app.stack(true);
        keyboard=action("keyboard","Teclado",()->{collapse();viewer.stage.toggleKeyboard();});
        viewer.stage.changed=show->{keyboard.setText(show?"Ocultar":"Teclado");app.mark(keyboard,"keyboard",accent);};
        sound=action("audio","Silenciar",this::toggleAudio);
        app.fill(actions,keyboard);actions.addView(new Space(app),dp(6),1);app.fill(actions,sound);
        app.add(panel,actions,0);
        app.add(panel,action("send","Pasar datos",()->{collapse();app.transferMenu();}),6);
        app.add(panel,action("settings","Puntero y zoom",()->{collapse();viewer.stage.showControls();}),6);
        app.add(panel,action("screen","Pantalla y calidad",()->{collapse();app.screenOptions();}),6);
        app.add(panel,action("audio","Lector del equipo",()->{collapse();viewer.reader();}),6);
        if(viewer.mac){
            if(!viewer.control)app.add(panel,action("lock","Permitir control",()->{collapse();app.controlGuide();}),6);
            Button unlock=action("lock","Desbloquear Mac",()->{
                collapse();
                viewer.unlockKeyboard(remoteUnlock);
            });
            app.add(panel,unlock,6);
        }else if(!remoteUnlock && app.selected(false).stream().noneMatch(key->key.secure)){
            app.add(panel,action("lock","Entrar a Windows",()->{collapse();app.openWindows();}),6);
        }
        List<Shortcut> items=app.selected(viewer.mac);
        for(int i=0;i<items.size();i+=2){
            LinearLayout line=app.stack(true);app.fill(line,tile(items.get(i)));
            if(i+1<items.size()){line.addView(new Space(app),dp(6),1);app.fill(line,tile(items.get(i+1)));}
            app.add(panel,line,6);
        }
        LinearLayout footer=app.stack(true);
        info=app.text("",11,app.theme.muted,false);app.fill(footer,info);
        Button exit=action("exit","Salir",()->app.end("Desconectado."));
        exit.setBackground(app.ripple(app.theme.accent,12));exit.setTextColor(app.theme.onAccent);
        app.mark(exit,"exit",app.theme.onAccent);footer.addView(exit,dp(96),-2);app.add(panel,footer,8);

        FrameLayout tab=new FrameLayout(app);handle=tab;
        tab.setContentDescription("Atajos");tab.setFocusable(true);tab.setOnClickListener(v->expand());
        ImageView grip=new ImageView(app);grip.setImageDrawable(new Glyph("next",accent,dp(22)));
        GradientDrawable bg=app.shape(app.theme.card,0);int r=dp(16);
        bg.setCornerRadii(new float[]{0,0,r,r,r,r,0,0});grip.setBackground(bg);
        tab.addView(grip,new LayoutParams(dp(26),dp(62),Gravity.LEFT|Gravity.CENTER_VERTICAL));
        addView(tab,new LayoutParams(dp(48),dp(74),Gravity.LEFT|Gravity.CENTER_VERTICAL));
        dim=()->grip.animate().alpha(.68f).translationX(-dp(6)).setDuration(220).start();
        drawer.setVisibility(GONE);shade.setVisibility(GONE);postDelayed(dim,2300);
    }
    private int dp(int n){return app.dp(n);}
    private Button action(String glyph,String title,Runnable run){
        Button b=app.button(title,false,run);b.setTextSize(13);b.setTag(13);b.setSingleLine(false);b.setMinHeight(dp(48));
        b.setBackground(app.ripple(app.theme.secondary,12));b.setTextColor(accent);
        b.setPadding(dp(7),0,dp(7),0);app.mark(b,glyph,accent);
        return b;
    }
    private void toggleAudio(){
        viewer.toggleAudio();
    }
    private View tile(Shortcut key){
        LinearLayout card=app.stack(false);card.setGravity(Gravity.CENTER);card.setMinimumHeight(dp(53));
        card.setBackground(app.ripple(tileColor,12));card.setPadding(dp(4),dp(5),dp(4),dp(5));
        boolean rdp=!viewer.mac && !supportsSas && key.secure;
        TextView title=app.text(rdp?"Seguridad":key.title,13,app.theme.ink,true);title.setGravity(Gravity.CENTER);card.addView(title);
        if(!key.combo.isEmpty()){
            TextView label=app.text(rdp?"Kiwy · Windows":key.combo,11,app.theme.muted,false);label.setGravity(Gravity.CENTER);card.addView(label);
        }
        card.setContentDescription(rdp?"Abrir Kiwy · Windows":key.title+" "+key.combo);
        card.setOnClickListener(v->{collapse();
            if(rdp)app.openWindows();
            else viewer.shortcut(key);
        });
        return card;
    }
    void updateInfo(){
        String text=viewer.resolution+"\n"+viewer.audioStatus();
        if(!text.contentEquals(info.getText()))info.setText(text);
        String title=viewer.muted()?"Oír audio":"Silenciar";
        if(!title.contentEquals(sound.getContentDescription())){
            sound.setText(title);app.mark(sound,viewer.muted()?"mute":"audio",accent);
        }
    }
    private void expand(){
        removeCallbacks(dim);handle.setVisibility(GONE);shade.setVisibility(VISIBLE);
        updateInfo();viewer.stage.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        drawer.setVisibility(VISIBLE);drawer.scrollTo(0,0);drawer.setTranslationX(-dp(84));drawer.setAlpha(.25f);
        drawer.animate().alpha(1).translationX(0).setDuration(155).start();
        keyboard.requestFocus();schedule();
    }
    boolean expanded(){return drawer.getVisibility()==VISIBLE;}
    void collapse(){
        removeCallbacks(timeout);drawer.animate().cancel();drawer.setVisibility(GONE);shade.setVisibility(GONE);
        handle.setVisibility(VISIBLE);viewer.stage.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);viewer.stage.requestFocus();
    }
    private void schedule(){
        removeCallbacks(timeout);
        android.view.accessibility.AccessibilityManager manager=app.getSystemService(android.view.accessibility.AccessibilityManager.class);
        if(manager.isEnabled() || !isInTouchMode() || app.keepPanelOpen())return;
        postDelayed(timeout,4000);
    }
    @Override public boolean dispatchTouchEvent(MotionEvent e){
        int a=e.getActionMasked();
        if(a==MotionEvent.ACTION_DOWN)removeCallbacks(timeout);
        boolean handled=super.dispatchTouchEvent(e);
        if(expanded() && (a==MotionEvent.ACTION_UP || a==MotionEvent.ACTION_CANCEL))schedule();
        return handled;
    }
    @Override protected void onDetachedFromWindow(){
        removeCallbacks(timeout);removeCallbacks(dim);viewer.stage.changed=null;
        super.onDetachedFromWindow();
    }
}
