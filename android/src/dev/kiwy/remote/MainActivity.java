package dev.kiwy.remote;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.view.*;
import android.widget.*;
import java.io.IOException;
import java.util.concurrent.*;
import java.util.HashSet;
import java.util.Set;
import org.json.*;

public final class MainActivity extends Activity {
    final ExecutorService io=Executors.newSingleThreadExecutor();
    KiwyTheme theme;
    private int ink,accent,muted,secondary;
    private LinearLayout root,body;
    private TextView notice;
    private ScrollView scroll;
    private final Updates updates=new Updates();
    private ProgressBar connecting;
    private Runnable waiting;
    private Button retryAccess;
    private boolean pairing,foreground;
    private Discovery discovery;
    private TextView discoveryState;
    private LinearLayout discovered;
    private Set<String> listed=java.util.Collections.emptySet();
    private CheckBox remember;
    private boolean stopped,manualVisible;
    private int retries;
    private float fontScale;
    private final Runnable reconnect=this::startViewer;
    private Host host, previous;
    private JSONObject account;
    private boolean busy,stars;
    private Viewer viewer;
    private NativeDesktop windows;
    private boolean configuring;
    private EditText addressField;
    private LinearLayout heading;
    private ShortcutSheet sheet;
    private int generation;
    private SharedPreferences prefs;
    int dp(int n){return Math.round(getResources().getDisplayMetrics().density*n);}
    GradientDrawable shape(int color,int radius){
        GradientDrawable bg=new GradientDrawable();bg.setColor(color);bg.setCornerRadius(dp(radius));return bg;
    }
    LinearLayout stack(boolean row){
        LinearLayout group=new LinearLayout(this);group.setOrientation(row?0:1);
        if(row)group.setGravity(Gravity.CENTER_VERTICAL);
        return group;
    }
    void add(LinearLayout parent,View v,int top){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.topMargin=dp(top);parent.addView(v,p);
    }
    void fill(LinearLayout parent,View v){parent.addView(v,new LinearLayout.LayoutParams(0,-2,1));}
    TextView text(String s,int size,int color,boolean bold){
        TextView t=new TextView(this);t.setText(s);t.setTextSize(size);t.setTag(size);t.setTextColor(color);
        if(bold)t.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
        return t;
    }
    Button button(String s,boolean primary,Runnable action){
        Button b=new Button(this);b.setAllCaps(false);b.setStateListAnimator(null);b.setElevation(0);b.setText(s);b.setTextSize(15);b.setTag(15);b.setMinHeight(dp(48));b.setMinimumHeight(dp(48));
        b.setBackground(ripple(primary?accent:secondary,14));b.setTextColor(primary?theme.onAccent:ink);
        b.setMinWidth(dp(48));b.setMinimumWidth(dp(48));b.setPadding(dp(12),dp(9),dp(12),dp(9));
        b.setOnClickListener(v->{if(!busy)action.run();});return b;
    }
    android.graphics.drawable.RippleDrawable ripple(int color,int radius){
        return new android.graphics.drawable.RippleDrawable(android.content.res.ColorStateList.valueOf(theme.dark?0x4affffff:0x34000000),shape(color,radius),shape(Color.WHITE,radius));
    }
    void mark(TextView t,String name,int color){
        Glyph glyph=new Glyph(name,color,dp(18));
        if(!(t instanceof Button)){
            t.setCompoundDrawables(glyph,null,null,null);t.setCompoundDrawablePadding(dp(6));return;
        }
        // An inline icon keeps the pair centered at every width.
        String label=t.getText().toString().replace("￼  ","");
        android.text.SpannableString line=new android.text.SpannableString("￼  "+label);
        int align=android.os.Build.VERSION.SDK_INT>=29?android.text.style.DynamicDrawableSpan.ALIGN_CENTER:
            android.text.style.DynamicDrawableSpan.ALIGN_BOTTOM;
        line.setSpan(new android.text.style.ImageSpan(glyph,align),0,1,android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        t.setText(line);t.setContentDescription(label);
    }
    ImageButton icon(String name,String label,int color,Runnable action){
        ImageButton b=new ImageButton(this);b.setContentDescription(label);
        b.setImageDrawable(new Glyph(name,color,dp(22)));b.setBackground(ripple(0,23));
        b.setMinimumWidth(dp(48));b.setMinimumHeight(dp(48));b.setPadding(0,0,0,0);
        b.setOnClickListener(v->{if(!busy)action.run();});return b;
    }
    private LinearLayout card(){
        LinearLayout panel=stack(false);
        GradientDrawable tile=shape(theme.card,20);tile.setStroke(dp(1),theme.border);
        panel.setBackground(tile);
        panel.setPadding(dp(18),dp(18),dp(18),dp(18));add(body,panel,14);return panel;
    }
    // Reflow without recreating the activity or disconnecting when rotating the phone.
    private LinearLayout adaptive(View left,View right,int gap){
        LinearLayout group=new LinearLayout(this){
            private int mode=-1;
            @Override protected void onMeasure(int width,int height){
                int next=MeasureSpec.getSize(width)>=dp(606)?HORIZONTAL:VERTICAL;
                if(mode!=next){
                    mode=next;setOrientation(mode);setGravity(Gravity.CENTER_VERTICAL);
                    for(int i=0;i<2;i++){
                        boolean wide=mode==HORIZONTAL;
                        LayoutParams params=new LayoutParams(wide?0:-1,-2,wide?1:0);
                        if(i==1){if(wide)params.leftMargin=dp(24);else params.topMargin=dp(gap);}
                        getChildAt(i).setLayoutParams(params);
                    }
                }
                super.onMeasure(width,height);
            }
        };
        group.addView(left);group.addView(right);return group;
    }
    private void gradient(View panel){
        GradientDrawable bg=new GradientDrawable(GradientDrawable.Orientation.TL_BR,theme.dark?new int[]{0xff232529,0xff16171b}:new int[]{0xff242529,0xff090a0b});
        bg.setCornerRadius(dp(20));bg.setStroke(dp(1),theme.border);panel.setBackground(bg);
    }
    private Button hero(String label,String glyph,Runnable action){
        Button b=button(label,true,action);b.setBackground(ripple(theme.highlight,14));b.setTextColor(Color.BLACK);
        mark(b,glyph,Color.BLACK);return b;
    }
    private void immersive(boolean hide){
        if(android.os.Build.VERSION.SDK_INT>=30){
            WindowInsetsController controller=getWindow().getInsetsController();
            if(controller==null)return;
            if(hide){
                controller.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                controller.hide(WindowInsets.Type.systemBars());
            }else controller.show(WindowInsets.Type.systemBars());
        }else root.setSystemUiVisibility(hide?View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY|View.SYSTEM_UI_FLAG_FULLSCREEN|
            View.SYSTEM_UI_FLAG_HIDE_NAVIGATION:View.SYSTEM_UI_FLAG_VISIBLE);
        root.requestApplyInsets();
    }
    public void onCreate(Bundle saved){
        super.onCreate(saved);
        DirectFile.coldStart(getCacheDir());StreamDestination.coldStart(this);
        theme=new KiwyTheme(this);
        ink=theme.ink;accent=theme.accent;muted=theme.muted;secondary=theme.secondary;
        fontScale=getResources().getConfiguration().fontScale;
        setVolumeControlStream(android.media.AudioManager.STREAM_MUSIC);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        prefs=getSharedPreferences("kiwy",MODE_PRIVATE);
        root=stack(false);setContentView(root);
        root.setOnApplyWindowInsetsListener((v,i)->{
            if(android.os.Build.VERSION.SDK_INT>=30){
                Insets edge=i.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.ime()|WindowInsets.Type.displayCutout());
                v.setPadding(edge.left,edge.top,edge.right,edge.bottom);
                if(activeStage()!=null)activeStage().ime(i.isVisible(WindowInsets.Type.ime()));
            }else{
                v.setPadding(i.getSystemWindowInsetLeft(),i.getSystemWindowInsetTop(),i.getSystemWindowInsetRight(),i.getSystemWindowInsetBottom());
                if(activeStage()!=null)activeStage().ime(i.getSystemWindowInsetBottom()>dp(100));
            }
            return i;
        });
        discovery=new Discovery(getSystemService(android.net.ConnectivityManager.class),this::showDiscovery);
        if(saved==null)updates.check(this,false);
        String incoming=getIntent().getStringExtra("host");
        String last=prefs.getString("last",null);
        if(saved!=null && saved.containsKey("section")){
            show(Section.valueOf(saved.getString("section")));restorePosition(saved);
        }else if(saved==null && incoming==null)show(Section.HOME);
        else if(saved!=null && saved.getBoolean("login")){
            if(saved.getBoolean("previous") && last!=null)previous=new Host(this,last);
            login(saved.getString("draft",""));
            restoreForm(saved);
            if(saved.getBoolean("settings"))settings();
            restorePosition(saved);
        }else if(last==null || incoming!=null)login(incoming==null?"":incoming);
        else{
            login("");
            if(prefs.getBoolean("resume/"+last,prefs.contains(last)))access(last,true,false,saved);
        }
    }
    private Stage activeStage(){return viewer!=null?viewer.stage:windows!=null?windows.stage:null;}
    private Bundle screenState(Bundle out){
        if(section!=null)out.putString("section",section.name());
        out.putBoolean("login",account==null);
        out.putBoolean("previous",previous!=null);
        out.putBoolean("settings",configuring);
        out.putBoolean("stars",stars);
        out.putInt("scroll",scroll==null?0:scroll.getScrollY());
        if(account==null && addressField!=null){
            out.putString("draft",Address.draft(addressField.getText().toString()));
            out.putBoolean("manual",manualVisible);
            out.putBoolean("remember",remember!=null && remember.isChecked());
            out.putInt("caret",addressField.getSelectionStart());
        }
        View focus=getCurrentFocus();
        if(focus!=null && focus==addressField)out.putString("focus","address");
        else if(focus!=null && focus==remember)out.putString("focus","remember");
        else if(focus instanceof Button)out.putString("button",((Button)focus).getText().toString());
        return out;
    }
    @Override protected void onSaveInstanceState(Bundle out){
        super.onSaveInstanceState(out);screenState(out);
    }
    private void restoreForm(Bundle state){
        if(remember!=null)remember.setChecked(state.getBoolean("remember"));
        if(state.getBoolean("manual"))showManual(false);
    }
    private void restorePosition(Bundle state){
        ScrollView current=scroll;
        current.post(()->{
            if(scroll!=current)return;
            String label=state.getString("button");
            if(!configuring && account==null && "address".equals(state.getString("focus"))){
                addressField.requestFocus();
                addressField.setSelection(Math.max(0,Math.min(state.getInt("caret"),addressField.length())));
            }else if(!configuring && account==null && "remember".equals(state.getString("focus")))remember.requestFocus();
            else if(label!=null)for(View view:current.getFocusables(View.FOCUS_FORWARD))
                if(view instanceof Button && label.contentEquals(((Button)view).getText())){view.requestFocus();break;}
            current.scrollTo(0,state.getInt("scroll"));
        });
    }
    @Override public void onConfigurationChanged(android.content.res.Configuration configuration){
        super.onConfigurationChanged(configuration);
        if(fontScale==configuration.fontScale)return;
        fontScale=configuration.fontScale;
        if(viewer!=null || windows!=null){resizeText(root);return;}
        Bundle state=screenState(new Bundle());
        if(section!=null){show(section);restorePosition(state);return;}
        if(account==null){login(state.getString("draft",""));restoreForm(state);}
        else dashboard(account);
        if(state.getBoolean("settings"))settings();
        restorePosition(state);
    }
    private void resizeText(View view){
        if(view instanceof TextView && view.getTag() instanceof Integer)
            ((TextView)view).setTextSize((Integer)view.getTag());
        if(view instanceof ViewGroup){
            ViewGroup group=(ViewGroup)view;
            for(int i=0;i<group.getChildCount();i++)resizeText(group.getChildAt(i));
        }
    }
    private void magicGuide(){
        new AlertDialog.Builder(this)
            .setTitle("¿Dónde encuentro mi MagicDNS?")
            .setMessage("Es el nombre completo de la computadora en Tailscale. Ejemplo\nmi-pc.ejemplo.ts.net\n\n"+
                "1. Abre Tailscale en el teléfono y en la computadora. Usa la misma red privada.\n\n"+
                "2. En la lista Machines (Equipos) de Tailscale, elige la computadora que quieres abrir. Copia su nombre completo, incluido .ts.net.\n\n"+
                "3. Vuelve a Kiwy, toca Usar enlace y pega el nombre. También sirve el enlace que aparece en Compartir → Copiar enlace en la computadora.\n\n"+
                "Si no aparece el nombre, pide al administrador que active MagicDNS en DNS. Para conectar, la computadora debe autorizar tu teléfono.")
            .setPositiveButton("Entendido",null)
            .setNeutralButton("Abrir Machines",(d,i)->{
                try{startActivity(new Intent(Intent.ACTION_VIEW,android.net.Uri.parse("https://login.tailscale.com/admin/machines")));}
                catch(ActivityNotFoundException unavailable){status("Abre login.tailscale.com/admin/machines en tu navegador.");}
            }).show();
    }
    private void discoveryCard(Set<String> visible){
        listed=new HashSet<>(visible);
        LinearLayout panel=card();
        add(panel,section("En tu red Tailscale",ink),0);
        discoveryState=text("Buscando Kiwy Remote…",14,muted,false);
        discoveryState.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        add(panel,discoveryState,5);
        discovered=stack(false);add(panel,discovered,0);
        add(panel,button("¿Dónde encuentro mi MagicDNS?",false,this::magicGuide),8);
        if(foreground)startDiscovery();
    }
    private void startDiscovery(){
        if(discovered==null || viewer!=null || windows!=null || configuring)return;
        Set<String> hints=new HashSet<>(prefs.getStringSet("computers",java.util.Collections.emptySet()));
        if(account!=null){
            JSONArray rows=account.optJSONArray("devices");
            if(rows!=null)for(int i=0;i<rows.length();i++){
                JSONObject d=rows.optJSONObject(i);
                if(d!=null && d.optBoolean("online") && !d.optBoolean("viewer") && !d.optString("url").isEmpty())
                    hints.add(d.optString("url"));
            }
        }
        discovery.start(hints);
    }
    private void showDiscovery(String label,java.util.List<String> origins){
        if(discovered==null || !foreground)return;
        discoveryState.setText(label);
        if(label.startsWith("Buscando Kiwy"))return;
        discovered.removeAllViews();
        for(String origin:origins){
            if(listed.contains(origin))continue;
            String name=Address.windowsName(origin).split("[.]")[0];
            add(discovered,button(name+"  ·  Abrir",true,()->access(origin,account==null?remember.isChecked():prefs.getBoolean("resume/"+origin,true),true)),7);
        }
    }
    @Override protected void onResume(){
        super.onResume();foreground=true;startDiscovery();
    }
    @Override protected void onPause(){
        foreground=false;discovery.stop();super.onPause();
    }
    private void layout(String title){
        root.removeCallbacks(reconnect);
        discovery.stop();discovered=null;
        root.removeAllViews();root.setBackgroundColor(theme.page);
        LinearLayout bar=stack(true);bar.setPadding(dp(14),dp(5),dp(10),dp(5));
        if(section!=null)bar.addView(icon("menu","Abrir menú",ink,this::drawer));
        else if(configuring || previous!=null || account==null)bar.addView(icon("back","Volver",ink,this::goBack));
        else{
            ImageView logo=new ImageView(this);
            int id=getResources().getIdentifier("kiwy_mark","drawable",getPackageName());
            if(id!=0){logo.setImageResource(id);logo.setColorFilter(theme.accent,PorterDuff.Mode.SRC_IN);}
            else logo.setImageDrawable(getApplicationInfo().loadIcon(getPackageManager()));
            logo.setScaleType(ImageView.ScaleType.FIT_CENTER);
            logo.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            bar.addView(logo,dp(40),dp(40));
        }
        TextView brand=text("Kiwy Remote",19,ink,true);brand.setPadding(dp(10),0,dp(6),0);
        brand.setMaxLines(2);brand.setEllipsize(android.text.TextUtils.TruncateAt.END);
        brand.setTypeface(Typeface.create("sans-serif",Typeface.BOLD));fill(bar,brand);
        if(section==Section.HOME){
            Button qr=button("Usar QR",false,()->startActivity(new Intent(this,DirectActivity.class)));
            mark(qr,"qr",ink);qr.setBackground(ripple(0,14));bar.addView(qr);
        }else if(section==null && !configuring){
            if(account!=null)bar.addView(icon("refresh","Actualizar",ink,this::refresh));
            bar.addView(icon("settings","Ajustes",accent,this::settings));
        }
        add(root,bar,0);
        connecting=new ProgressBar(this,null,android.R.attr.progressBarStyleHorizontal);
        connecting.setIndeterminate(true);connecting.setVisibility(busy?View.VISIBLE:View.GONE);
        root.addView(connecting,-1,dp(8));
        notice=text("",14,accent,true);notice.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);notice.setPadding(dp(20),0,dp(20),dp(6));add(root,notice,0);
        status("");
        retryAccess=button("Reintentar",false,()->{});
        retryAccess.setVisibility(View.GONE);add(root,retryAccess,0);
        scroll=new ScrollView(this);body=stack(false);
        body.setPadding(dp(18),dp(5),dp(18),dp(30));scroll.addView(body);
        root.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
        heading=stack(true);
        TextView page=text(title,24,ink,true);page.setAccessibilityHeading(true);
        page.setTypeface(Typeface.create("sans-serif",Typeface.BOLD));
        fill(heading,page);if(section!=Section.HOME)add(body,heading,0);
    }
    void status(String message){ notice.setText(message);notice.setVisibility(message.isEmpty()?View.GONE:View.VISIBLE); }
    private LinearLayout linkBox,manualChoice;
    private void showManual(boolean focus){
        manualVisible=true;
        if(manualChoice!=null)manualChoice.setVisibility(View.GONE);
        linkBox.setVisibility(View.VISIBLE);
        if(focus){
            addressField.requestFocus();
            linkBox.post(()->scroll.smoothScrollTo(0,linkBox.getTop()));
        }
    }
    private TextView section(String value,int color){
        TextView heading=text(value,20,color,true);
        heading.setAccessibilityHeading(true);
        return heading;
    }
    private void tailscaleHelp(){
        new AlertDialog.Builder(this).setTitle("Preparar acceso privado")
            .setMessage("1. En el teléfono y la computadora, abre Tailscale e inicia sesión en la misma red privada. Activa la VPN del teléfono. Si Android solicita permiso de conexión, confirma que indica Tailscale.\n\n"+
                "2. En la computadora abre Kiwy Remote → Compartir. En Mac permite la grabación de pantalla para ver la imagen y Accesibilidad para controlar el equipo. En Windows permite compartir solo con el dispositivo elegido.\n\n"+
                "3. En Vincular dispositivo, comprueba el nombre del teléfono y autorízalo. Vuelve aquí para escanear el QR privado o pegar el enlace HTTPS.")
            .setNegativeButton("Cerrar",null).setPositiveButton("Abrir Tailscale",(d,i)->{
                Intent launch=getPackageManager().getLaunchIntentForPackage("com.tailscale.ipn");
                if(launch==null){status("Para esta opción necesitas Tailscale. También puedes conectar por código desde Inicio.");return;}
                try{startActivity(launch);}catch(ActivityNotFoundException e){status("Abre Tailscale desde la lista de aplicaciones.");}
            }).show();
    }
    private void screenPermission(boolean video){
        String purpose=video?"compartir la imagen":"usar el mouse y el teclado";
        String panel=video?"Grabación de pantalla y audio del sistema":"Accesibilidad";
        new AlertDialog.Builder(this).setTitle(video?"Permite ver la Mac":"Permite controlar la Mac")
            .setMessage("Para "+purpose+", realiza estos pasos en la Mac que comparte.\n\n"+
                "1. Abre Configuración del Sistema → Privacidad y seguridad → "+panel+".\n\n"+
                "2. Activa Kiwy Remote. Si no aparece, abre Compartir esta Mac en Kiwy y solicita el permiso.\n\n"+
                "3. Si macOS lo indica, cierra y vuelve a abrir Kiwy. Activa Compartir y comprueba el estado antes de reintentar.")
            .setNegativeButton(video?"Cerrar":"Seguir en solo vista",null).setPositiveButton("Volver a conectar",(d,i)->{
                if(viewer!=null)end("");
                retries=0;startViewer();
            }).show();
    }
    void controlGuide(){screenPermission(false);}
    // A null section is the private network flow, which keeps its own back stack.
    private enum Section {
        HOME("Inicio","home"), DEVICES("Equipos","screen"), FILES("Archivos","folder"), SETTINGS("Ajustes","settings");
        final String label,glyph;
        Section(String label,String glyph){this.label=label;this.glyph=glyph;}
    }
    private static final int QUICK=16;
    private Section section;
    private boolean openingQuick;
    private SharedPreferences quickPrefs(){return getSharedPreferences("quick",MODE_PRIVATE);}
    private String quickOrigin(){return quickPrefs().getString("origin",QuickLobby.DEFAULT_ORIGIN);}

    private void show(Section next){
        if(section!=null && next!=section)getSystemService(android.view.inputmethod.InputMethodManager.class).hideSoftInputFromWindow(root.getWindowToken(),0);
        section=next;account=null;previous=null;configuring=false;
        addressField=null;remember=null;manualVisible=false;linkBox=manualChoice=null;
        if(next==Section.SETTINGS){settings();return;}
        layout(next.label);
        if(next==Section.FILES){
            LinearLayout files=card();
            TextView title=section("Archivos recibidos",ink);mark(title,"folder",accent);add(files,title,0);
            add(files,text("Al aceptar un envío eliges dónde guardarlo. Si elegiste otra carpeta, búscala en la app Archivos de Android.",15,muted,false),8);
            add(files,button("Abrir Descargas",true,()->{
                try{startActivity(new Intent(DownloadManager.ACTION_VIEW_DOWNLOADS));}
                catch(ActivityNotFoundException|SecurityException unavailable){status("Abre Descargas en la app Archivos de Android.");}
            }),14);
            add(body,text("Para enviar un archivo, abre una conexión y elige Enviar archivo.",15,muted,false),18);
            return;
        }
        QuickStore store=new QuickStore(this,quickOrigin());
        if(next==Section.HOME){
            QuickHome cards=new QuickHome(this,store.knownNumber());
            add(body,adaptive(cards.local(false,()->quick(null)),cards.remote(this::quick),14),6);
        }
        QuickDirectory.render(this,body,store,next==Section.DEVICES,this::quick,
            ()->show(Section.DEVICES),()->show(next));
    }
    private void drawer(){
        getSystemService(android.view.inputmethod.InputMethodManager.class).hideSoftInputFromWindow(root.getWindowToken(),0);
        Dialog menu=new Dialog(this);
        menu.requestWindowFeature(Window.FEATURE_NO_TITLE);
        Window window=menu.getWindow();
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        window.setGravity(Gravity.START|Gravity.TOP);
        window.setBackgroundDrawable(new android.graphics.drawable.ColorDrawable(theme.page));
        ScrollView pane=new ScrollView(this);
        LinearLayout list=stack(false);list.setPadding(dp(14),dp(20),dp(14),dp(24));pane.addView(list);
        LinearLayout top=stack(true);
        TextView title=text("Kiwy Remote",20,ink,true);title.setAccessibilityHeading(true);
        title.setPadding(dp(12),0,0,0);fill(top,title);
        top.addView(icon("close","Cerrar menú",ink,menu::dismiss));add(list,top,0);
        for(Section next:Section.values()){
            boolean selected=next==section;
            Button entry=button(next.label,false,()->{menu.dismiss();if(!selected)show(next);});
            entry.setTextSize(17);entry.setTextColor(selected?accent:ink);entry.setSelected(selected);
            entry.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
            entry.setCompoundDrawables(new Glyph(next.glyph,selected?accent:muted,dp(23)),null,null,null);
            entry.setCompoundDrawablePadding(dp(16));entry.setMinHeight(dp(54));
            entry.setBackground(ripple(selected?(theme.dark?0xff213220:0xffeaf6e1):0,14));
            add(list,entry,next==Section.HOME?22:6);
        }
        menu.setContentView(pane);menu.setCanceledOnTouchOutside(true);
        View.OnLayoutChangeListener fit=(v,l,t,r,b,oldL,oldT,oldR,oldB)->{
            if(r-l!=oldR-oldL)window.setLayout(Math.min(dp(320),Math.round((r-l)*0.85f)),-1);
        };
        root.addOnLayoutChangeListener(fit);
        menu.setOnDismissListener(d->root.removeOnLayoutChangeListener(fit));
        window.setLayout(Math.min(dp(320),Math.round(root.getWidth()*0.85f)),-1);
        menu.show();
    }
    private void quick(String dial){
        if(!foreground || openingQuick || busy)return;
        if(ShareSession.current!=null){status("Cierra la asistencia activa antes de continuar.");return;}
        SharedPreferences settings=quickPrefs();
        String origin=quickOrigin(),name=settings.getString("name","Android");
        try{QuickProfile.origin(origin);QuickProfile.clean(name);}
        catch(IllegalArgumentException e){status("Revisa el nombre y el servidor en Ajustes.");return;}
        Runnable launch=()->{
            if(!foreground || openingQuick || isFinishing() || !origin.equals(quickOrigin()))return;
            settings.edit().putString("origin",origin).putString("approvedOrigin",origin).apply();
            openingQuick=true;
            startActivityForResult(new Intent(this,DirectActivity.class).putExtra("quick",true)
                .putExtra("dial",dial).putExtra("origin",origin),QUICK);
        };
        // Older versions stored 'origin' only after the user approved the service.
        if(origin.equals(settings.getString("approvedOrigin",settings.getString("origin",null))))launch.run();
        else new AlertDialog.Builder(this).setTitle("¿Usar este servidor de Kiwy?")
            .setMessage(origin+"\n\nEl servidor asigna tu código y recibe tu nombre ("+name+"), una credencial exclusiva y datos de conexión. Cloudflare recibe tu IP para buscar una ruta directa.\n\nCompartir pantalla y dar control requieren tu permiso.")
            .setNegativeButton("Cancelar",null).setPositiveButton(dial==null?"Confiar y activar":"Confiar y conectar",(d,i)->launch.run()).show();
    }
    private void quickSettings(){
        SharedPreferences settings=quickPrefs();
        LinearLayout form=stack(false);form.setPadding(dp(22),dp(8),dp(22),dp(8));
        TextView nameLabel=text("Nombre visible",15,ink,true);add(form,nameLabel,0);
        EditText name=new EditText(this);name.setSingleLine();name.setText(settings.getString("name","Android"));
        name.setId(View.generateViewId());nameLabel.setLabelFor(name.getId());add(form,name,0);
        TextView serverLabel=text("Servidor HTTPS",15,ink,true);add(form,serverLabel,12);
        EditText server=new EditText(this);server.setSingleLine();server.setInputType(17);server.setText(quickOrigin());
        server.setId(View.generateViewId());serverLabel.setLabelFor(server.getId());add(form,server,0);
        add(form,text("Cada servidor tiene su propio código y sus propios equipos guardados.",14,muted,false),6);
        add(form,button("Usar servidor de Kiwy",false,()->server.setText(QuickLobby.DEFAULT_ORIGIN)),8);
        ScrollView pane=new ScrollView(this);pane.addView(form);
        AlertDialog dialog=new AlertDialog.Builder(this).setTitle("Nombre y servidor").setView(pane)
            .setNegativeButton("Cancelar",null).setPositiveButton("Guardar",null).show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{
            String next,alias;
            try{alias=QuickProfile.clean(name.getText().toString());}
            catch(IllegalArgumentException invalid){name.setError("Usa entre 1 y 48 caracteres.");return;}
            try{next=QuickProfile.origin(server.getText().toString());}
            catch(IllegalArgumentException invalid){server.setError("Usa una dirección HTTPS sin ruta.");return;}
            SharedPreferences.Editor edit=settings.edit().putString("name",alias);
            if(!next.equals(quickOrigin()))edit.putString("origin",next).putString("approvedOrigin","");
            edit.apply();dialog.dismiss();status("Datos de conexión guardados.");
        });
    }
    private void openTailnet(){
        login("");
        String last=prefs.getString("last",null);
        if(last!=null && prefs.getBoolean("resume/"+last,prefs.contains(last)))access(last,true,false);
    }
    private void connectionOptions(){
        LinearLayout options=card();
        add(options,section("Conexiones",ink),0);
        Button profile=button("Nombre y servidor",false,this::quickSettings);
        mark(profile,"settings",ink);add(options,profile,12);
        Button extra=button("Más formas de conectar",false,()->{});
        LinearLayout advanced=stack(false);
        advanced.setVisibility(View.GONE);
        extra.setOnClickListener(v->{
            boolean expanded=advanced.getVisibility()==View.VISIBLE;
            advanced.setVisibility(expanded?View.GONE:View.VISIBLE);
            extra.setText(expanded?"Más formas de conectar":"Ocultar opciones");
            mark(extra,expanded?"plus":"close",ink);
        });
        mark(extra,"plus",ink);add(options,extra,8);add(options,advanced,0);
        add(advanced,button("Usar QR",false,()->startActivity(new Intent(this,DirectActivity.class))),10);
        add(advanced,button("Red privada de Tailscale",false,this::openTailnet),8);
        add(advanced,text("Asistencia con servidor propio",16,ink,true),18);
        add(advanced,button("Unirme a una invitación",false,()->startActivity(new Intent(this,PairingActivity.class))),10);
        add(advanced,button("Compartir este Android",false,()->startActivity(new Intent(this,ShareActivity.class))),8);
    }
    private void login(String address){
        section=null;
        configuring=false;
        if(account!=null)previous=host;
        account=null;stars=false;layout(previous!=null?"Agregar equipo":"Red privada");
        LinearLayout trusted=card();
        TextView remote=section("Controlar con Tailscale",ink);mark(remote,"lock",accent);add(trusted,remote,0);
        add(trusted,text("Conecta ambos equipos a Tailscale y autoriza este teléfono en la computadora.",15,muted,false),6);
        remember=new CheckBox(this);remember.setText("Recordar mi sesión si el equipo lo permite");remember.setTextColor(ink);
        remember.setChecked(true);remember.setEnabled(!pairing);remember.setMinimumHeight(dp(48));
        add(trusted,remember,8);
        add(trusted,text("Al escanear, Kiwy verifica el permiso y agrega la computadora automáticamente.",14,muted,false),4);
        Button qr=button("Escanear QR",true,()->ScanActivity.requestScan(this,false));
        mark(qr,"qr",theme.onAccent);add(trusted,qr,14);
        LinearLayout box=linkBox=card();
        TextView label=text("Enlace privado o nombre MagicDNS",16,ink,true);add(box,label,0);
        EditText url=addressField=new EditText(this);url.setSingleLine();url.setTextSize(15);url.setInputType(17);
        url.setTextColor(ink);url.setHintTextColor(muted);url.setId(View.generateViewId());label.setLabelFor(url.getId());url.setSaveEnabled(false);
        url.setHint("mi-pc.ejemplo.ts.net");url.setText(address);add(box,url,8);
        manualChoice=null;manualVisible=!address.trim().isEmpty();
        if(!manualVisible){
            box.setVisibility(View.GONE);
            LinearLayout manual=manualChoice=stack(false);
            add(manual,button("Usar enlace en lugar del QR",false,()->showManual(true)),0);
            add(trusted,manual,8);
        }
        Button guide=button("Cómo dar acceso",false,this::tailscaleHelp);
        guide.setBackground(ripple(theme.card,12));add(trusted,guide,4);
        add(box,button("Continuar con Tailscale",true,()->access(url.getText().toString(),remember.isChecked(),true)),15);
        discoveryCard(java.util.Collections.emptySet());
        savedButtons(java.util.Collections.emptySet());
        if(manualVisible)scroll.post(()->{if(account==null && !configuring && linkBox==box)scroll.scrollTo(0,box.getTop());});
    }
    private void savedButtons(Set<String> visible){
        Set<String> origins=new java.util.TreeSet<>(prefs.getStringSet("computers",java.util.Collections.emptySet()));
        String last=prefs.getString("last",null);
        if(last!=null)origins.add(last);
        origins.removeAll(visible);
        if(origins.isEmpty())return;
        LinearLayout panel=card();
        add(panel,text(account==null?"Equipos guardados":"Otros equipos guardados",17,ink,true),0);
        for(String origin:origins){
            String name=Address.windowsName(origin).split("[.]")[0];
            add(panel,button(name,false,()->access(origin,account!=null ? prefs.getBoolean("resume/"+origin,true) : remember.isChecked(),true)),6);
        }
    }
    private void stage(int check,String text){
        runOnUiThread(()->{if(check==generation && busy)status(text);});
    }
    private void access(String address,boolean keep,boolean explicit){
        access(address,keep,explicit,null);
    }
    private void access(String address,boolean keep,boolean explicit,Bundle restore){
        if(busy || isFinishing() || isDestroyed())return;
        final String origin;
        try{origin=Address.normalize(address,prefs.getString("last",null));}
        catch(IllegalArgumentException invalid){
            String error="El enlace no es válido. Escanea el QR de Kiwy Remote.";
            if(account==null && manualVisible){addressField.requestFocus();addressField.setError(error);}
            status(error);return;
        }
        String name=Address.windowsName(origin).split("[.]")[0];
        retryAccess.setOnClickListener(v->{if(!busy)access(origin,account==null && remember!=null ? remember.isChecked() : keep,explicit);});
        pairing=true;
        if(remember!=null)remember.setEnabled(false);
        int check=generation+1;
        final class Selection {Host target; boolean persisted,restored,allowed;}
        Selection selected=new Selection();
        run((explicit?"Verificando el permiso de ":"Recuperando tu sesión en ")+name+"…",()->{
            Host target=selected.target=new Host(this,origin);
            JSONObject me;
            try{me=target.get("/kiwy/me");}
            catch(Host.Expired expired){me=new JSONObject();}
            selected.restored=me.optBoolean("authenticated");
            selected.allowed=me.optBoolean("canRemember",!me.optBoolean("temporaryHost"));
            if(!selected.restored){
                stage(check,"Iniciando sesión con Tailscale…");
                me=target.post("/kiwy/login",new JSONObject().put("remember",keep && selected.allowed));
            }
            if(!me.optBoolean("authenticated"))throw new IOException("No se pudo iniciar sesión.");
            stage(check,"Guardando "+name+"…");
            selected.allowed=selected.allowed && me.optBoolean("canRemember",!me.optBoolean("temporaryHost"));
            if(!keep || !selected.allowed)target.forgetSaved();
            Set<String> origins=new HashSet<>(prefs.getStringSet("computers",java.util.Collections.emptySet()));
            origins.add(origin);
            selected.persisted=prefs.edit().putStringSet("computers",origins).putString("last",origin)
                .putBoolean("resume/"+origin,keep && target.savedSession()).commit();
            return me;
        },result->{
            host=selected.target;stars=restore!=null && restore.getBoolean("stars");dashboard(result);
            if(restore!=null){
                if(restore.getBoolean("settings"))settings();
                restorePosition(restore);
            }
            if(!selected.persisted)status("Conectado. No se pudo guardar el equipo en el teléfono.");
            else if(keep && !selected.allowed)status("Conectado. Este equipo permite solo sesiones temporales.");
            else if(keep && !host.savedSession())status("Equipo agregado. Android no pudo guardar la sesión. Puedes volver a entrar desde Equipos guardados.");
            else if(explicit)status(name+" agregado"+(keep?" · Sesión guardada":" · Solo esta sesión"));
            else status((selected.restored?"Sesión recuperada · ":"Nueva sesión con Tailscale · ")+name);
        });
    }
    private void backToHost(){
        if(previous!=null && !busy){
            host=previous;previous=null;login(host.origin);refresh();
        }
    }
    private void refresh(){run("Consultando equipos…",()->host.get("/kiwy/me"),this::dashboard);}
    private String scope(JSONObject result){
        return "added/"+result.optString("tailnet")+"/"+result.optString("login");
    }
    private String deviceKey(JSONObject d){return d.optString("id")+"@"+d.optString("url");}
    private Set<String> saved(JSONObject result){
        return new HashSet<>(prefs.getStringSet(scope(result),java.util.Collections.emptySet()));
    }
    private void removeHost(JSONObject d){
        JSONObject active=account;
        new AlertDialog.Builder(this).setTitle("Quitar "+d.optString("name"))
            .setMessage("Se quitará de este teléfono y se eliminará la sesión local guardada. Los permisos de Tailscale y los favoritos no cambian.")
            .setNegativeButton("Cancelar",null).setPositiveButton("Quitar",(dialog,which)->{
                new Inbox(this,prefs,scope(active),d.optString("url")).forget();
                Set<String> added=saved(active);added.remove(deviceKey(d));
                SharedPreferences.Editor edit=prefs.edit().putStringSet(scope(active),added);
                String removed=Address.normalize(d.optString("url"),null);
                Set<String> origins=new HashSet<>(prefs.getStringSet("computers",java.util.Collections.emptySet()));
                origins.remove(removed);
                edit.putStringSet("computers",origins).remove("resume/"+removed);
                if(d.optBoolean("host")){
                    edit.remove("last").apply();
                    host.forget();account=null;previous=null;
                    String next="";
                    JSONArray rows=directory(active,added);
                    for(int i=0;i<rows.length();i++){
                        JSONObject row=rows.optJSONObject(i);
                        if(row!=null && added.contains(deviceKey(row))){next=row.optString("url");break;}
                    }
                    login(next);
                }else{
                    edit.remove(Address.normalize(d.optString("url"),null)).apply();
                    dashboard(active);
                }
            }).show();
    }
    private void selectHost(JSONObject d){
        Host current=host;
        Host target=new Host(this,d.optString("url"));
        run("Comprobando Kiwy Remote…",()->{
            try{return target.get("/kiwy/me");}
            catch(Host.Expired e){return new JSONObject().put("authenticated",false);}
        },result->{
            if(result.optBoolean("authenticated")){
                host=target;dashboard(result);
            }else {host=current;login(target.origin);}
        });
    }
    // Persist only public presentation fields, scoped to the verified account. Never
    // carry host, permission, session or online flags across directory responses.
    private JSONArray directory(JSONObject active,Set<String> added){
        String key="cards/"+scope(active);
        java.util.LinkedHashMap<String,JSONObject> rows=new java.util.LinkedHashMap<>();
        JSONArray devices=active.optJSONArray("devices");
        if(devices!=null)for(int i=0;i<devices.length();i++){
            JSONObject row=devices.optJSONObject(i);
            if(row==null || row.optBoolean("viewer") || !added.contains(deviceKey(row)))continue;
            try{
                if(!Address.normalize(row.optString("url"),null).equals(row.optString("url")))continue;
                rows.put(deviceKey(row),row);
            }catch(IllegalArgumentException ignored){}
        }
        try{
            JSONArray cached=new JSONArray(prefs.getString(key,"[]"));
            for(int i=0;i<cached.length();i++){
                JSONObject old=cached.optJSONObject(i);
                if(old!=null && added.contains(deviceKey(old)) && !rows.containsKey(deviceKey(old)) &&
                   Address.normalize(old.optString("url"),null).equals(old.optString("url")))
                    rows.put(deviceKey(old),old.put("cached",true));
            }
        }catch(JSONException|IllegalArgumentException ignored){}
        for(String id:added){
            if(rows.containsKey(id))continue;
            int boundary=id.indexOf('@');
            if(boundary<1)continue;
            try{
                String url=Address.normalize(id.substring(boundary+1),null);
                if(!url.equals(id.substring(boundary+1)))continue;
                rows.put(id,new JSONObject().put("id",id.substring(0,boundary)).put("url",url)
                    .put("name",Address.windowsName(url)).put("cached",true));
            }catch(JSONException|IllegalArgumentException ignored){}
        }
        JSONArray safe=new JSONArray();
        for(JSONObject item:rows.values()){
            JSONObject card=new JSONObject();
            for(String field:new String[]{"id","url","name","os","favorite"})
                try{card.put(field,item.opt(field));}catch(JSONException ignored){}
            safe.put(card);
        }
        prefs.edit().putString(key,safe.toString()).apply();
        return new JSONArray(rows.values());
    }
    private String expiry(JSONObject result){
        JSONArray sessions=result.optJSONArray("sessions");
        long expires=result.optLong("grantExpires");
        if(sessions!=null)for(int i=0;i<sessions.length();i++){
            JSONObject item=sessions.optJSONObject(i);
            if(item!=null && item.optBoolean("current") && item.optLong("expires")>0){
                long until=item.optLong("expires");
                expires=expires>0?Math.min(until,expires):until;
            }
        }
        String text=result.optBoolean("temporaryHost")?"Acceso temporal":"Sesión activa";
        if(expires>0 && expires<100000000000L)
            text+=" hasta "+java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.SHORT,java.text.DateFormat.SHORT).format(new java.util.Date(expires*1000));
        return text;
    }
    private void dashboard(JSONObject result){
        if(!result.optBoolean("authenticated")){account=null;login(host.origin);return;}
        prefs.edit().putString("last",host.origin).apply();
        previous=null;account=result;layout("Mis equipos");status("");
        Button addHost=button("Agregar",false,()->login(""));
        mark(addHost,"plus",accent);addHost.setContentDescription("Agregar equipo");heading.addView(addHost);
        LinearLayout filters=stack(true);filters.setBackground(shape(secondary,16));filters.setPadding(dp(4),dp(4),dp(4),dp(4));
        for(boolean favorites:new boolean[]{false,true}){
            Button filter=button(favorites?"Favoritos":"Todos",false,()->{stars=favorites;dashboard(account);});
            filter.setTextColor(stars==favorites?accent:muted);filter.setSelected(stars==favorites);
            filter.setBackground(ripple(stars==favorites?theme.card:0,13));filter.setMinHeight(dp(48));filter.setMinimumHeight(dp(48));
            filter.setPadding(dp(10),0,dp(10),0);fill(filters,filter);
        }
        body.removeView(heading);
        add(body,adaptive(heading,filters,10),0);
        add(body,button("Volver a Inicio",false,()->show(Section.HOME)),12);
        JSONArray devices=result.optJSONArray("devices");int count=0;
        Set<String> added=saved(result);
        if(devices!=null)for(int i=0;i<devices.length();i++){
            JSONObject row=devices.optJSONObject(i);
            if(row!=null && row.optBoolean("host") && host.origin.equals(row.optString("url"))){
                if(added.add(deviceKey(row)))prefs.edit().putStringSet(scope(result),added).apply();
            }
        }
        Set<String> visible=new HashSet<>();
        devices=directory(result,added);
        if(devices!=null)for(int pass=0;pass<2;pass++)for(int i=0;i<devices.length();i++){
            JSONObject d=devices.optJSONObject(i);if(d==null || !added.contains(deviceKey(d)))continue;
            boolean favorite=d.optBoolean("favorite");
            if((stars && !favorite) || (pass==0)!=favorite)continue;
            visible.add(d.optString("url"));
            count++;LinearLayout box=card();gradient(box);
            LinearLayout top=stack(true);
            boolean online=d.optBoolean("online");
            int tone=online?theme.highlight:0xffcfd1d6;
            String device=d.optString("name");
            boolean cached=d.optBoolean("cached");
            TextView badge=text(d.optBoolean("host")?"Kiwy disponible":cached?"Guardado · Sin verificar":
                online?"En VPN · Verificar acceso":"Sin conexión",13,tone,true);
            mark(badge,"screen",tone);fill(top,badge);
            if(!cached)top.addView(icon(favorite?"saved":"star",favorite?"Quitar favorito de "+device:"Agregar favorito de "+device,favorite?theme.highlight:Color.WHITE,
                ()->run("Guardando…",()->host.post("/kiwy/favorite",new JSONObject().put("id",d.getString("id")).put("enabled",!favorite)),this::dashboard)));
            top.addView(icon("more","Opciones de "+device,Color.WHITE,()->new AlertDialog.Builder(this)
                .setTitle(d.optString("name")).setItems(new String[]{"Quitar de mis equipos"},(dialog,index)->removeHost(d)).show()));
            LinearLayout details=stack(false),actions=stack(false);
            add(box,adaptive(details,actions,14),0);
            add(details,top,0);
            add(details,text(d.optString("name"),21,Color.WHITE,true),1);
            String os=d.optString("os");if(os.equalsIgnoreCase("macos"))os="macOS";
            if(!os.isEmpty())add(details,text(os+(cached?"":"  ·  "+d.optString("ip")),14,0xffd6d8dd,false),4);
            if(d.optBoolean("host")){
                add(details,text(expiry(result),13,0xffd6d8dd,false),4);
                Button open=hero("Conectar","connect",()->{retries=0;startViewer();});
                open.setContentDescription("Conectar a "+device);add(actions,open,0);
                LinearLayout transfers=stack(true);
                String[] names={"Pasar datos","Portapapeles"};
                for(int j=0;j<2;j++){
                    if(j==1)transfers.addView(new Space(this),dp(7),1);
                    Button b=button(names[j],false,j==0?this::transferMenu:this::clipboard);
                    b.setTextSize(13);b.setTextColor(Color.WHITE);b.setBackground(ripple(0x1fffffff,13));
                    b.setPadding(dp(6),dp(6),dp(6),dp(6));mark(b,j==0?"send":"clipboard",Color.WHITE);b.setContentDescription(names[j]+" de "+device);fill(transfers,b);
                }
                add(actions,transfers,8);
                if("windows".equalsIgnoreCase(os))
                    add(actions,button("Entrar a Windows bloqueado",false,this::openWindows),8);
            }else if((online || cached) && !d.optBoolean("viewer") && !d.optString("url").isEmpty()){
                Button select=hero("Verificar acceso","connect",()->selectHost(d));
                select.setContentDescription("Verificar acceso a "+device);add(actions,select,0);
            }else actions.setVisibility(View.GONE);
        }
        if(!stars){discoveryCard(visible);savedButtons(visible);}
        if(count==0)add(body,text(stars?"Toca la estrella de un equipo para verlo aquí.":"Agrega un equipo con su código QR.",15,muted,false),24);
    }
    void openWindows(){
        if(account==null || host==null || windows!=null)return;
        run("Verificando la PC…",()->host.get("/kiwy/me"),info->{
            if(!info.optBoolean("authenticated")){if(viewer!=null)end("");login(host.origin);return;}
            JSONArray rows=info.optJSONArray("devices");
            JSONObject pc=null;
            if(rows!=null)for(int i=0;i<rows.length();i++){
                JSONObject row=rows.optJSONObject(i);
                if(row!=null && row.optBoolean("host")){pc=row;break;}
            }
            String pin=info.optString("windowsCertificate");
            if(pc==null || !pc.optBoolean("host") || !"windows".equalsIgnoreCase(pc.optString("os")) ||
                !pin.matches("[0-9A-F]{64}")){
                status("Necesitas Kiwy 0.5 en la PC, Escritorio remoto y autenticación de nivel de red. Vuelve a compartir.");return;
            }
            NativeDesktop.prompt(this,pc.optString("ip"),pin,Address.windowsName(host.origin));
        });
    }
    int currentRequest(){return generation;}
    boolean validRequest(int request){return request==generation && !stopped && !isFinishing() && !isDestroyed();}
    void showWindows(NativeDesktop desktop){
        if(viewer!=null)end("");
        discovery.stop();
        windows=desktop;root.removeAllViews();immersive(true);
        root.addView(desktop,new LinearLayout.LayoutParams(-1,0,1));
        notice=desktop.label;
    }
    void exitWindows(String message){
        if(windows==null)return;
        cancelTransfer();generation++;busy=false;
        NativeDesktop old=windows;windows=null;old.close();
        immersive(false);dashboard(account);status(message);
    }
    private Inbox inbox(){
        return new Inbox(this,prefs,scope(account),host.origin);
    }
    private String computerName(){
        if(account==null)return "la computadora";
        JSONArray devices=account.optJSONArray("devices");
        if(devices!=null)for(int i=0;i<devices.length();i++){
            JSONObject d=devices.optJSONObject(i);
            if(d!=null && d.optBoolean("host"))return d.optString("name","la computadora");
        }
        return "la computadora";
    }
    private void folderOptions(){
        if(account==null || host==null)return;
        Inbox folder=inbox();
        String[] options=folder.configured()?new String[]{"Abrir carpeta","Cambiar carpeta","Preguntar cada vez"}:
            new String[]{"Elegir carpeta"};
        new AlertDialog.Builder(this).setTitle("Recepción desde "+computerName())
            .setItems(options,(dialog,index)->{
                if(!folder.configured() || index==1){folderGuide();return;}
                if(index==2){
                    folder.forget();
                    if(configuring)settings();
                    status("Se preguntará dónde guardar cada archivo. Tus archivos se conservan.");
                    return;
                }
                openFolder(folder);
            }).setNegativeButton("Cerrar",null).show();
    }
    private void openFolder(Inbox folder){
        Runnable launch=()->{
            Intent open=folder.open();
            if(open==null)return;
            try{startActivity(open);}
            catch(ActivityNotFoundException|SecurityException e){
                new AlertDialog.Builder(this).setTitle("Ubicación en el teléfono")
                    .setMessage("Abre la app Archivos y busca esta carpeta.\n\n"+folder.location()+
                        "\n\nSi se movió o cambió el permiso, selecciona otra carpeta.")
                    .setNegativeButton("Cerrar",null).setPositiveButton("Elegir otra",(d,i)->folderGuide()).show();
            }
        };
        if(activeStage()==null)launch.run();
        else new AlertDialog.Builder(this).setTitle("Abrir la carpeta")
            .setMessage("Al cambiar a la app Archivos se desconectará el visor.")
            .setNegativeButton("Cancelar",null).setPositiveButton("Abrir",(d,i)->launch.run()).show();
    }
    private void folderGuide(){
        new AlertDialog.Builder(this).setTitle("Elige dónde recibir archivos")
            .setMessage("1. En Archivos, abre Documentos y crea una carpeta exclusiva para "+computerName()+".\n\n"+
                "2. Entra en ella y toca Usar esta carpeta. Android pedirá permiso para leer y escribir en esa carpeta y sus subcarpetas.\n\n"+
                "3. Confirma solo si la ubicación es correcta. Kiwy recordará esta carpeta para este equipo y cuenta. Cada transferencia requiere tu confirmación.\n\n"+
                "Puedes volver a Preguntar cada vez sin borrar tus archivos.")
            .setNegativeButton("Cancelar",null).setPositiveButton("Elegir carpeta",(d,i)->chooseDocument(
                new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION|
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION|Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION|
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION),11)).show();
    }
    private void saveVerified(Host target,IncomingFile current,java.io.File temp){
        saving=current;staged=temp;
        Inbox folder=inbox();
        if(!folder.configured()){
            chooseDocument(new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .setType("application/octet-stream").putExtra(Intent.EXTRA_TITLE,current.name),9);
            return;
        }
        String[] name={current.name};
        transfer(target,"Guardando en "+folder.location()+"…",()->{
            try{name[0]=folder.save(target,current,temp);return null;}
            finally{temp.delete();}
        },ignored->{
            discardStaged();status("Guardado en "+folder.location());
            new AlertDialog.Builder(this).setTitle("Archivo guardado")
                .setMessage(name[0]+"\n"+folder.location()).setNegativeButton("Listo",null)
                .setPositiveButton("Abrir carpeta",(d,i)->openFolder(folder)).show();
        },this::discardStaged);
    }
    private void sendFolderGuide(){
        new AlertDialog.Builder(this).setTitle("Enviar una carpeta como ZIP")
            .setMessage("Selecciona solo la carpeta que quieras compartir. Android pedirá acceso a su contenido y subcarpetas. Se enviarán todos los archivos a "+computerName()+". El ZIP temporal se elimina al terminar.")
            .setNegativeButton("Cancelar",null).setPositiveButton("Seleccionar",(d,i)->chooseDocument(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE),10)).show();
    }
    private IncomingFile saving;
    private java.io.File staged;
    private Host pickerHost;
    private void discardStaged(){
        if(staged!=null){staged.delete();staged=null;}
        saving=null;
    }
    private final Runnable pickerExpired=()->{
        pickerHost=null;discardStaged();
        if(viewer!=null)end("Selector cerrado por tiempo de espera.");
        if(windows!=null)exitWindows("Selector cerrado por tiempo de espera.");
    };
    void incoming(IncomingFile file){
        Toast.makeText(this,"Archivo disponible en Atajos → Pasar datos",Toast.LENGTH_SHORT).show();
    }
    void transferMenu(){
        if(account==null || host==null)return;
        ScrollView list=new ScrollView(this);
        LinearLayout group=stack(false);list.addView(group);
        group.setPadding(dp(20),dp(6),dp(20),dp(8));
        AlertDialog dialog=new AlertDialog.Builder(this).setTitle("Pasar datos · "+computerName())
            .setView(list).setNegativeButton("Cerrar",null).create();
        add(group,section("Recibir en Android",ink),0);
        add(group,text(inbox().location(),14,muted,false),4);
        add(group,button("Recibir archivo de la computadora",true,()->{dialog.dismiss();receiveFile();}),10);
        add(group,button("Carpeta de recepción",false,()->{dialog.dismiss();folderOptions();}),8);
        add(group,section("Enviar desde Android",ink),20);
        add(group,text("Carpeta de recepción del otro equipo (Descargas por defecto)",14,muted,false),4);
        add(group,button("Enviar archivos",false,()->{dialog.dismiss();file();}),10);
        add(group,button("Enviar carpeta como ZIP",false,()->{dialog.dismiss();sendFolderGuide();}),8);
        add(group,button("Texto y enlaces",false,()->{dialog.dismiss();clipboard();}),8);
        dialog.show();
    }
    private void receiveFile(){
        Host target=host;
        run("Consultando archivo copiado…",()->target.get("/api/clipboard-file"),item->{
            if(target!=host)return;
            try{
                IncomingFile current=new IncomingFile(item.optString("token"),item.optString("name"),item.optLong("size"));
                new AlertDialog.Builder(this).setTitle("Recibir archivo")
                    .setMessage(current.name+" · "+android.text.format.Formatter.formatFileSize(this,current.bytes)+"\n\nDestino en Android · "+inbox().location())
                    .setNegativeButton("Cancelar",null)
                    .setPositiveButton("Recibir",(alert,which)->{
                        if(host==target)transfer(target,"Recibiendo y verificando…",()->target.download(current),
                           temp->saveVerified(target,current,temp),null);
                    }).show();
            }catch(IllegalArgumentException e){status("Copia un archivo local en Finder o el Explorador.");}
        });
    }
    private Future<?> transferTask;
    private AlertDialog progress;
    private void cancelTransfer(){
        if(progress==null)return;
        generation++;busy=false;
        transferTask.cancel(true);discardStaged();
        progress.dismiss();progress=null;
        status("Cancelación solicitada. Verifica el último archivo antes de reenviar.");
    }
    private void transfer(Host target,String label,Callable<java.io.File> work,
                          java.util.function.Consumer<java.io.File> success,Runnable retry){
        if(busy || target!=host || isFinishing() || isDestroyed())return;
        root.removeCallbacks(reconnect);
        int token=++generation;
        busy=true;
        progress=new AlertDialog.Builder(this).setTitle("Pasar datos").setMessage(label)
            .setCancelable(false).setNegativeButton("Cancelar",(d,i)->cancelTransfer()).show();
        transferTask=io.submit(()->{
            try{
                java.io.File temp=work.call();
                runOnUiThread(()->{
                    if(token!=generation || target!=host || isDestroyed()){
                        if(temp!=null)temp.delete();
                        return;
                    }
                    progress.dismiss();progress=null;busy=false;
                    success.accept(temp);
                });
            }catch(Exception e){
                runOnUiThread(()->{
                    if(token!=generation || isDestroyed())return;
                    progress.dismiss();progress=null;busy=false;
                    if(e instanceof Host.Expired){expired();status(message(e));return;}
                    status(message(e));
                    if(retry!=null)retry.run();
                });
            }
        });
    }
    private void uploadBatch(Host selected,TransferBatch<android.net.Uri> batch){
        int token=generation+1;
        String[] current={""};
        transfer(selected,"Preparando envío…",()->{
            batch.submit((uri,index,total)->{
                String name=current[0]=selected.displayName(uri);
                runOnUiThread(()->{if(generation==token && progress!=null)
                    progress.setMessage("Enviando "+index+" de "+total+" · "+name);});
                selected.upload(uri);
            });
            return null;
        },ignored->status(batch.confirmed()+" enviados · Carpeta de recepción del otro equipo (Descargas por defecto)"),()->{
            int confirmed=batch.confirmed();
            String report=confirmed+" de "+batch.size()+" confirmados. Revisa si ya llegó "+current[0]+
                " antes de repetirlo. Los confirmados no se enviarán de nuevo.";
            AlertDialog.Builder prompt=new AlertDialog.Builder(this).setTitle("Envío incompleto").setMessage(report)
                .setNegativeButton("Cerrar",null).setPositiveButton("Reintentar pendientes",(d,i)->uploadBatch(selected,batch));
            if(confirmed+1<batch.size())prompt.setNeutralButton("Omitir este archivo",(d,i)->{
                batch.skipUnconfirmed();uploadBatch(selected,batch);
            });
            prompt.show();
        });
    }
    private void chooseDocument(Intent intent,int code){
        pickerHost=host;root.removeCallbacks(pickerExpired);
        root.postDelayed(pickerExpired,120000);
        try{startActivityForResult(intent,code);}
        catch(ActivityNotFoundException e){pickerHost=null;discardStaged();root.removeCallbacks(pickerExpired);status("No hay selector de archivos.");}
    }
    private void file(){
        Intent picker=new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*").addCategory(Intent.CATEGORY_OPENABLE);
        chooseDocument(picker.putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true),7);
    }
    protected void onActivityResult(int code,int result,Intent data){
        super.onActivityResult(code,result,data);
        if(code==QUICK){
            openingQuick=false;
            show(section==Section.DEVICES?Section.DEVICES:Section.HOME);
            if(result==RESULT_OK && data!=null && data.hasExtra("message"))status(data.getStringExtra("message"));
            return;
        }
        if(code==8 && result==RESULT_OK && data!=null){
            try{
                String link=Address.fromQR(data.getStringExtra("host"));
                access(link,remember!=null && remember.isChecked(),true);
            }catch(IllegalArgumentException invalid){status("QR no válido.");}
            return;
        }
        if(code!=7 && code!=9 && code!=10 && code!=11)return;
        root.removeCallbacks(pickerExpired);
        Host selected=pickerHost;pickerHost=null;
        if(result!=RESULT_OK || data==null || selected==null || selected!=host){discardStaged();return;}
        if(code!=7 && (data.getData()==null || !"content".equals(data.getData().getScheme()))){discardStaged();return;}
        if(code==11){
            if(account==null)return;
            Inbox folder=inbox();
            run("Verificando la carpeta…",()->{
                try{folder.choose(data);}
                catch(SecurityException|IllegalArgumentException e){throw new IOException("Android denegó el acceso. Elige otra carpeta desde Pasar datos.",e);}
                return new JSONObject();
            },ignored->{if(configuring)settings();status("Carpeta de recepción · "+folder.location());});
        }else if(code==10){
            transfer(selected,"Comprimiendo y enviando…",()->{selected.uploadFolder(data.getData());return null;},
                ignored->status("ZIP enviado a la carpeta de recepción del otro equipo (Descargas por defecto)."),null);
        }else if(code==9 && saving!=null && staged!=null){
            IncomingFile toSave=saving;
            java.io.File cache=staged;
            transfer(selected,"Guardando archivo…",()->{
                try{selected.publish(toSave,cache,data.getData());return null;}
                finally{cache.delete();}
            },ignored->{discardStaged();status("Guardado · "+toSave.name);},this::discardStaged);
        }else if(code==7){
            java.util.LinkedHashSet<android.net.Uri> files=new java.util.LinkedHashSet<>();
            if(data.getData()!=null)files.add(data.getData());
            if(data.getClipData()!=null)for(int i=0;i<data.getClipData().getItemCount();i++)files.add(data.getClipData().getItemAt(i).getUri());
            if(files.isEmpty() || files.stream().anyMatch(uri->uri==null || !"content".equals(uri.getScheme()))){status("Elige archivos del teléfono.");return;}
            uploadBatch(selected,new TransferBatch<>(files));
        }
    }
    void clipboard(){
        EditText input=new EditText(this);input.setHint("Escribe o pega un enlace o texto");input.setMinLines(2);
        new AlertDialog.Builder(this).setTitle("Portapapeles remoto").setView(input)
          .setNegativeButton("Cancelar",null)
          .setPositiveButton("Enviar",(d,w)->{
              String value=input.getText().toString();
              if(value.isEmpty())return;
              run("Enviando…",()->host.post("/api/clipboard",new JSONObject().put("text",value)),
                r->status("Copiado al portapapeles remoto."));
          }).setNeutralButton("Recibir",(d,w)->run("Leyendo…",()->host.get("/api/clipboard"),r->{
              getSystemService(ClipboardManager.class).setPrimaryClip(ClipData.newPlainText("Kiwy Remote",r.optString("text")));
              status("Texto copiado al teléfono.");
          })).show();
    }
    private Quality quality(){
        String fallback=prefs.getString("quality",Quality.HIGH.name());
        try{return Quality.valueOf(host==null || account==null?fallback:prefs.getString("quality/"+host.origin,fallback));}
        catch(IllegalArgumentException ex){return Quality.HIGH;}
    }
    java.util.List<Shortcut> selected(boolean mac){
        return Shortcut.selected(mac,prefs.getStringSet(Shortcut.preference(mac),null));
    }
    private String summary(boolean mac){
        java.util.List<String> labels=new java.util.ArrayList<>();
        for(Shortcut item:selected(mac))labels.add(item.title);
        return String.join(" · ",labels);
    }
    private void shortcuts(boolean mac,TextView sample){
        java.util.List<Shortcut> items=Shortcut.choices(mac);
        String key=Shortcut.preference(mac);
        Set<String> ids=new HashSet<>();
        for(Shortcut item:selected(mac))ids.add(item.id());
        String[] labels=new String[items.size()];boolean[] checked=new boolean[labels.length];
        for(int i=0;i<labels.length;i++){
            Shortcut item=items.get(i);checked[i]=ids.contains(item.id());
            labels[i]=item.title+(item.combo.isEmpty()?"":"   "+item.combo);
        }
        String title=mac?"macOS":"Windows";
        AlertDialog chooser=new AlertDialog.Builder(this).setTitle(title+" · "+ids.size()+" de "+Shortcut.LIMIT)
            .setMultiChoiceItems(labels,checked,(dialog,index,enabled)->{
                String id=items.get(index).id();
                AlertDialog picker=(AlertDialog)dialog;
                if((enabled && ids.size()==Shortcut.LIMIT) || (!enabled && ids.size()==1)){
                    picker.getListView().setItemChecked(index,!enabled);checked[index]=!enabled;
                    Toast.makeText(this,"Elige entre 1 y 6 atajos",Toast.LENGTH_SHORT).show();return;
                }
                if(enabled)ids.add(id);else ids.remove(id);
                picker.setTitle(title+" · "+ids.size()+" de "+Shortcut.LIMIT);
            })
            .setNeutralButton("Restablecer",(d,i)->{prefs.edit().remove(key).apply();sample.setText(summary(mac));})
            .setNegativeButton("Cancelar",null)
            .setPositiveButton("Guardar",(d,i)->{prefs.edit().putStringSet(key,ids).apply();sample.setText(summary(mac));}).create();
        chooser.show();
    }
    int cursorStyle(){
        int style=prefs.getInt("pointer.style",0);
        return style>=0 && style<PointerDesign.LABELS.length?style:0;
    }
    private void cursorSettings(){
        LinearLayout panel=card();
        add(panel,text("Cursor",18,ink,true),0);
        add(panel,text("Toca para elegir y probar. Al arrastrar, el cursor se marca en naranja.",14,muted,false),3);
        LinearLayout options=stack(true);
        add(panel,options,12);
        LinearLayout[] tiles=new LinearLayout[PointerDesign.LABELS.length];
        for(int i=0;i<tiles.length;i++){
            final int style=i;
            LinearLayout tile=tiles[i]=stack(false);
            if(i>0)options.addView(new Space(this),dp(7),1);
            fill(options,tile);
            tile.setPadding(0,dp(4),0,dp(10));
            PointerLayer demo=new PointerLayer(this,style,true);
            tile.addView(demo,-1,dp(52));
            TextView label=text(PointerDesign.LABELS[i],14,accent,true);
            label.setGravity(Gravity.CENTER);add(tile,label,0);
            tile.setContentDescription(PointerDesign.LABELS[i]+(style==2?", clic en el centro":", clic en la punta"));
            tile.setOnClickListener(v->{
                prefs.edit().putInt("pointer.style",style).apply();
                showCursorSelection(tiles);demo.click(false);
            });
        }
        showCursorSelection(tiles);
    }
    private void showCursorSelection(LinearLayout[] tiles){
        int selected=cursorStyle();
        for(int i=0;i<tiles.length;i++){
            GradientDrawable bg=shape(i==selected?secondary:theme.card,15);
            if(i==selected)bg.setStroke(dp(2),accent);
            tiles[i].setBackground(bg);tiles[i].setSelected(i==selected);
        }
    }
    private void settings(){
        configuring=true;layout("Ajustes");
        try{
            String installed=getPackageManager().getPackageInfo(getPackageName(),0).versionName;
            add(body,text(getApplicationInfo().loadLabel(getPackageManager())+" · Android "+installed,15,muted,true),8);
        }catch(android.content.pm.PackageManager.NameNotFoundException ignored){}
        add(body,button("Buscar actualizaciones",false,()->updates.check(this,true)),8);
        if(section==Section.SETTINGS)connectionOptions();
        LinearLayout qualityCard=card();
        add(qualityCard,section("Calidad de imagen",ink),0);
        add(qualityCard,text(account==null?"Preferencia inicial para equipos nuevos.":"Se aplica a este equipo en la próxima conexión.",14,muted,false),3);
        RadioGroup group=new RadioGroup(this);add(qualityCard,group,6);
        String[] detail={"Máximo detalle","Uso diario","Redes lentas"};
        for(Quality q:Quality.values()){
            RadioButton radio=new RadioButton(this);
            radio.setId(q.ordinal()+1);radio.setText(q.label+"  ·  "+detail[q.ordinal()]);
            radio.setTextColor(ink);radio.setTextSize(15);radio.setMinHeight(dp(48));
            radio.setBackground(ripple(0,12));group.addView(radio,-1,-2);
        }
        group.check(quality().ordinal()+1);
        group.setOnCheckedChangeListener((g,id)->{
            if(id>0)prefs.edit().putString(account==null?"quality":"quality/"+host.origin,Quality.values()[id-1].name()).apply();
        });
        CheckBox keep=new CheckBox(this);keep.setText("Mantener abiertos los atajos hasta cerrarlos");
        keep.setTextColor(ink);keep.setChecked(keepPanelOpen());
        keep.setOnCheckedChangeListener((v,checked)->prefs.edit().putBoolean("panel.keep",checked).apply());
        add(qualityCard,keep,8);
        if(section==null){
            LinearLayout help=card();add(help,section("Permisos y conexión",ink),0);
            add(help,text("Prepara la red privada y autoriza este teléfono en la computadora.",14,muted,false),5);
            add(help,button("Cómo dar acceso",false,this::tailscaleHelp),10);
        }
        cursorSettings();
        LinearLayout commands=card();
        add(commands,text("Atajos de la pestaña",18,ink,true),0);
        add(commands,text("Elige de 1 a 6 por sistema. Puedes mantener la pestaña abierta en los ajustes superiores.",14,muted,false),4);
        for(boolean mac:new boolean[]{true,false}){
            LinearLayout row=stack(true);row.setPadding(dp(10),dp(12),dp(10),dp(12));row.setBackground(ripple(secondary,15));
            LinearLayout content=stack(false);fill(row,content);
            add(content,text(mac?"macOS":"Windows",16,accent,true),0);
            TextView sample=text(summary(mac),13,muted,false);add(content,sample,3);
            ImageView arrow=new ImageView(this);arrow.setImageDrawable(new Glyph("next",accent,dp(22)));row.addView(arrow);
            row.setContentDescription(mac?"Editar atajos de macOS":"Editar atajos de Windows");
            row.setOnClickListener(v->shortcuts(mac,sample));add(commands,row,10);
        }
        if(account!=null){
            LinearLayout downloads=card();
            TextView heading=text("Archivos recibidos",18,ink,true);mark(heading,"folder",accent);add(downloads,heading,0);
            add(downloads,text("Desde "+computerName(),14,muted,false),6);
            add(downloads,text(inbox().location(),16,accent,true),3);
            add(downloads,button("Carpeta de recepción",false,this::folderOptions),12);
            LinearLayout profile=card();add(profile,text("Cuenta de Tailscale",17,ink,true),0);
            add(profile,text(account.optString("login")+"  ·  "+account.optString("tailnet"),14,muted,false),5);
            add(profile,button("Cerrar sesión",false,()->run("Cerrando…",()->host.post("/kiwy/logout",new JSONObject()),
                ignored->{
                    prefs.edit().putBoolean("resume/"+host.origin,false).apply();
                    configuring=false;previous=null;account=null;login("");status("Sesión cerrada.");
                })),10);
        }
    }
    boolean keepPanelOpen(){return prefs.getBoolean("panel.keep",false);}
    void updateSound(){if(sheet!=null)sheet.updateInfo();}
    private void startViewer(){
        if(viewer!=null || windows!=null || stopped || busy || host==null || account==null)return;
        root.removeCallbacks(reconnect);
        run("Preparando escritorio…",()->host.get("/api/status"),this::connect);
    }
    private String displayName(JSONObject d){
        if(d==null)return "Pantalla no disponible";
        int w=d.optInt("pixelWidth",d.optInt("width")),h=d.optInt("pixelHeight",d.optInt("height"));
        return d.optString("name",d.optString("id"))+" · "+w+" × "+h+(w<h?" · Vertical":"");
    }
    void screenOptions(){
        Viewer target=viewer;
        if(target==null)return;
        run("Consultando pantallas…",()->host.get("/api/status"),info->{
            if(viewer!=target)return;
            JSONArray displays=info.optJSONArray("displays");
            if(displays==null || displays.length()==0){status("No hay pantallas disponibles.");return;}
            String[] labels=new String[displays.length()+1];labels[0]="Cambiar calidad · "+quality().label;
            for(int i=0;i<displays.length();i++)labels[i+1]=displayName(displays.optJSONObject(i));
            new AlertDialog.Builder(this).setTitle("Cambiar y reconectar")
                .setNegativeButton("Cancelar",null).setItems(labels,(d,index)->{
                    if(viewer!=target)return;
                    if(index==0){
                        String[] qualities=new String[Quality.values().length];
                        for(Quality q:Quality.values())qualities[q.ordinal()]=q.label+" · "+q.mbps+" Mbps";
                        new AlertDialog.Builder(this).setTitle("Calidad · Este equipo")
                            .setNegativeButton("Cancelar",null).setItems(qualities,(a,n)->{
                                if(viewer!=target)return;
                                prefs.edit().putString("quality/"+host.origin,Quality.values()[n].name()).apply();
                                replaceViewer(info);
                            }).show();
                    }else{
                        JSONObject chosen=displays.optJSONObject(index-1);
                        if(chosen==null || chosen.optString("id").isEmpty()){status("Pantalla sin identificador.");return;}
                        prefs.edit().putString("screen/"+host.origin,chosen.optString("id")).apply();
                        replaceViewer(info);
                    }
                }).show();
        });
    }
    private void replaceViewer(JSONObject info){
        if(stopped || viewer==null)return;
        end("");retries=0;connect(info);
    }
    void retry(Viewer source,String message){
        if(stopped || viewer!=source)return;
        if(busy || pickerHost!=null || retries>=2){end(message+" Vuelve a conectar cuando tengas red.");return;}
        retries++;
        end("");status("Reconectando · "+retries+" de 2");
        Button cancel=button("Cancelar reconexión",false,()->{root.removeCallbacks(reconnect);dashboard(account);});
        body.addView(cancel,0,new LinearLayout.LayoutParams(-1,-2));
        root.postDelayed(reconnect,1500L*retries);
    }
    private void connect(JSONObject info){
        if(stopped || viewer!=null || windows!=null)return;
        if(!info.optBoolean("screenRecording",true)){
            if("macos".equalsIgnoreCase(info.optString("platform")))screenPermission(true);
            else status("El equipo no puede compartir la pantalla. Revisa los permisos del anfitrión.");
            return;
        }
        JSONArray displays=info.optJSONArray("displays");
        if(displays==null || displays.length()==0){status("No hay una pantalla disponible.");return;}
        JSONObject display=displays.optJSONObject(0);
        for(int i=0;i<displays.length();i++){
            JSONObject candidate=displays.optJSONObject(i);
            if(candidate!=null && candidate.optBoolean("primary")){display=candidate;break;}
        }
        String preferred=prefs.getString("screen/"+host.origin,"");
        for(int i=0;i<displays.length();i++){
            JSONObject item=displays.optJSONObject(i);
            if(item!=null && !preferred.isEmpty() && preferred.equals(item.optString("id")))display=item;
        }
        if(display==null || display.optString("id").isEmpty()){status("No se encontró la pantalla.");return;}
        String id=display.optString("id");
        if(!preferred.isEmpty() && !preferred.equals(id))
            Toast.makeText(this,"La pantalla guardada no está disponible. Se usará la principal.",Toast.LENGTH_LONG).show();
        viewer=new Viewer(this,host,id,"macos".equalsIgnoreCase(info.optString("platform")),info.optBoolean("accessibility",true),
            quality(),display.optInt("pixelWidth",display.optInt("width")),display.optInt("pixelHeight",display.optInt("height")));
        discovery.stop();
        root.removeAllViews();root.setBackgroundColor(0xff101114);
        immersive(true);
        FrameLayout canvas=new FrameLayout(this);canvas.setMotionEventSplittingEnabled(false);
        root.addView(canvas,new LinearLayout.LayoutParams(-1,0,1));
        canvas.addView(viewer.stage,-1,-1);
        notice=text("",13,theme.highlight,true);notice.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);notice.setBackground(shape(0xf0101114,14));
        notice.setPadding(dp(12),dp(6),dp(12),dp(6));notice.setGravity(Gravity.CENTER);
        FrameLayout.LayoutParams params=new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER_HORIZONTAL|Gravity.TOP);
        params.topMargin=dp(8);canvas.addView(notice,params);status("Conectando…");
        sheet=new ShortcutSheet(this,viewer,info.optBoolean("remoteUnlock",false));canvas.addView(sheet,-1,-1);
        viewer.start();
    }
    void videoReady(boolean control){
        if(!control){status(viewer!=null && viewer.mac?"Solo vista · Activa Accesibilidad en la Mac":"Solo vista · Control no disponible");return;}
        status("");
    }
    void end(String message){
        if(viewer==null)return;
        cancelTransfer();generation++;busy=false;
        Viewer old=viewer;viewer=null;sheet=null;old.stage.hideKeyboard();old.close();
        immersive(false);dashboard(account);status(message);
    }
    private void goBack(){
        if(section!=null){
            if(section==Section.HOME)super.onBackPressed();
            else show(Section.HOME);
            return;
        }
        if(pairing){status("Verificando el equipo… Espera a que termine la conexión.");return;}
        if(busy && viewer==null && windows==null)return;
        if(windows!=null){
            if(windows.stage.keyboard)windows.stage.hideKeyboard();else exitWindows("Sesión de Windows desconectada.");
        }else if(configuring){
            configuring=false;
            if(account==null){
                Bundle state=screenState(new Bundle());
                login(state.getString("draft",""));restoreForm(state);
            }
            else dashboard(account);
        }else if(sheet!=null && sheet.expanded())sheet.collapse();
        else if(viewer!=null && viewer.stage.keyboard)viewer.stage.hideKeyboard();
        else if(viewer!=null)end("Desconectado.");
        else if(previous!=null)backToHost();
        else show(Section.SETTINGS);
    }
    @Override public void onBackPressed(){goBack();}
    @Override protected void onStart(){super.onStart();stopped=false;if(viewer!=null)viewer.resumeChecks();}
    @Override protected void onStop(){
        stopped=true;root.removeCallbacks(reconnect);
        if(pairing){retryAccess.setVisibility(View.VISIBLE);status("Verificación interrumpida. Vuelve a intentarlo.");}
        cancelTransfer();generation++;complete();
        if(windows!=null && pickerHost==null)exitWindows("Se cerró la conexión de Windows al salir.");
        if(viewer!=null && pickerHost==null)end("Escritorio desconectado al salir de la app.");
        super.onStop();
    }
    @Override protected void onDestroy(){discovery.close();if(waiting!=null)root.removeCallbacks(waiting);cancelTransfer();discardStaged();root.removeCallbacks(pickerExpired);generation++;if(windows!=null)windows.close();if(viewer!=null)viewer.close();io.shutdown();super.onDestroy();}
    private void expired(){
        if(viewer!=null)end("");
        if(windows!=null)exitWindows("");
        login(host.origin);
    }
    interface Request{JSONObject get() throws Exception;}
    interface Result{void accept(JSONObject result);}
    String message(Exception e){
        if(e instanceof java.net.SocketTimeoutException)return "La computadora tardó demasiado. Comprueba que esté encendida y que Kiwy esté compartiendo.";
        if(e instanceof java.net.UnknownHostException || e instanceof java.net.ConnectException)
            return "No se pudo llegar al equipo. Abre Tailscale en ambos dispositivos y comprueba que Kiwy esté compartiendo.";
        return (e.getClass()==IOException.class || e instanceof Host.Expired) && e.getMessage()!=null?e.getMessage():"Revisa la VPN, el enlace y la app de la computadora.";
    }
    private void complete(){
        busy=false;
        if(waiting!=null){root.removeCallbacks(waiting);waiting=null;}
        if(connecting!=null)connecting.setVisibility(View.GONE);
        if(pairing && remember!=null)remember.setEnabled(true);
        pairing=false;
    }
    private void run(String label,Request work,Result success){
        if(busy || isFinishing() || isDestroyed())return;
        root.removeCallbacks(reconnect);
        busy=true;status(label);int check=++generation;
        retryAccess.setVisibility(View.GONE);
        connecting.setVisibility(View.VISIBLE);
        if(pairing){
            waiting=()->{
                if(check==generation && busy)status("Esperando respuesta de la computadora… Comprueba que Tailscale esté conectado.");
            };
            root.postDelayed(waiting,4500);
        }
        io.execute(()->{
            try{
                JSONObject result=work.get();
                runOnUiThread(()->{if(check==generation){complete();status("");success.accept(result);}});
            }catch(Exception e){runOnUiThread(()->{
                if(check!=generation)return;
                boolean checking=pairing;
                complete();
                if(checking)retryAccess.setVisibility(View.VISIBLE);
                else if(e instanceof Host.Expired)expired();
                status(message(e));
            });}
        });
    }
}
