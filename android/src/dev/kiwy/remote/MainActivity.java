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
    private final int ink=0xff102e37,green=0xff096658,muted=0xff526c70,mint=0xffdaf7ed;
    private LinearLayout root,body;
    private TextView notice;
    private ProgressBar progress;
    private CheckBox remember;
    private Runnable waiting;
    private Button retry;
    private boolean pairing,foreground;
    private Discovery discovery;
    private TextView discoveryState;
    private LinearLayout discovered;
    private Set<String> listed=java.util.Collections.emptySet();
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
        TextView t=new TextView(this);t.setText(s);t.setTextSize(size);t.setTextColor(color);
        if(bold)t.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
        return t;
    }
    Button button(String s,boolean primary,Runnable action){
        Button b=new Button(this);b.setAllCaps(false);b.setStateListAnimator(null);b.setElevation(0);b.setText(s);b.setTextSize(15);
        b.setBackground(ripple(primary?green:mint,14));b.setTextColor(primary?Color.WHITE:green);
        b.setMinWidth(dp(45));b.setMinimumWidth(dp(45));b.setPadding(dp(12),dp(9),dp(12),dp(9));
        b.setOnClickListener(v->{if(!busy)action.run();});return b;
    }
    android.graphics.drawable.RippleDrawable ripple(int color,int radius){
        return new android.graphics.drawable.RippleDrawable(android.content.res.ColorStateList.valueOf(0x416ebfa5),shape(color,radius),shape(Color.WHITE,radius));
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
        b.setMinimumWidth(dp(46));b.setMinimumHeight(dp(46));b.setPadding(0,0,0,0);
        b.setOnClickListener(v->{if(!busy)action.run();});return b;
    }
    private LinearLayout card(){
        LinearLayout panel=stack(false);panel.setBackground(shape(Color.WHITE,22));
        panel.setPadding(dp(16),dp(14),dp(16),dp(14));add(body,panel,14);return panel;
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
        GradientDrawable bg=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{0xff102832,0xff104039,0xff126658});
        bg.setCornerRadius(dp(22));panel.setBackground(bg);
    }
    private Button hero(String label,String glyph,Runnable action){
        Button b=button(label,true,action);b.setBackground(ripple(0xff86f1c5,14));b.setTextColor(ink);
        mark(b,glyph,ink);return b;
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
        setVolumeControlStream(android.media.AudioManager.STREAM_MUSIC);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        prefs=getSharedPreferences("kiwy",MODE_PRIVATE);
        root=stack(false);setContentView(root);
        root.setOnApplyWindowInsetsListener((v,i)->{
            if(android.os.Build.VERSION.SDK_INT>=30){
                Insets edge=i.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.ime()|WindowInsets.Type.displayCutout());
                v.setPadding(edge.left,edge.top,edge.right,edge.bottom);
                if(viewer!=null)viewer.stage.ime(i.isVisible(WindowInsets.Type.ime()));
            }else{
                v.setPadding(i.getSystemWindowInsetLeft(),i.getSystemWindowInsetTop(),i.getSystemWindowInsetRight(),i.getSystemWindowInsetBottom());
                if(viewer!=null)viewer.stage.ime(i.getSystemWindowInsetBottom()>dp(100));
            }
            return i;
        });
        discovery=new Discovery(getSystemService(android.net.ConnectivityManager.class),this::showDiscovery);
        if(saved==null)updates.check(this,false);
        String incoming=getIntent().getStringExtra("host");
        String last=prefs.getString("last",null);
        if(last==null || incoming!=null)login(incoming==null?"":incoming);
        else{
            login("");
            boolean resume=prefs.getBoolean("resume/"+last,prefs.contains(last));
            if(resume)access(last,true,false);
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
        add(panel,text("En tu red Tailscale",17,ink,true),0);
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
            add(discovered,button(name+"  ·  Abrir",true,()->access(origin,account==null?remember.isChecked():true,true)),7);
        }
    }
    @Override protected void onResume(){
        super.onResume();foreground=true;startDiscovery();
    }
    @Override protected void onPause(){
        foreground=false;discovery.stop();super.onPause();
    }
    private void layout(String title){
        discovery.stop();discovered=null;
        root.removeAllViews();root.setBackgroundColor(0xfff1f6f5);
        LinearLayout bar=stack(true);bar.setPadding(dp(14),dp(5),dp(10),dp(5));
        if(configuring || previous!=null)bar.addView(icon("back","Volver",ink,this::goBack));
        else{
            ImageView logo=new ImageView(this);logo.setImageDrawable(getApplicationInfo().loadIcon(getPackageManager()));
            bar.addView(logo,dp(34),dp(34));
        }
        fill(bar,text("  Kiwy Remote",19,ink,true));
        if(!configuring){
            if(account!=null)bar.addView(icon("refresh","Actualizar",ink,this::refresh));
            bar.addView(icon("settings","Configuración",green,this::settings));
        }
        add(root,bar,0);
        progress=new ProgressBar(this,null,android.R.attr.progressBarStyleHorizontal);
        progress.setIndeterminate(true);progress.setVisibility(View.GONE);
        root.addView(progress,-1,dp(8));
        notice=text("",14,green,true);
        notice.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);notice.setPadding(dp(20),0,dp(20),dp(6));add(root,notice,0);
        status("");
        retry=button("Reintentar",false,()->{});
        retry.setVisibility(View.GONE);add(root,retry,0);
        ScrollView scroll=new ScrollView(this);body=stack(false);
        body.setPadding(dp(18),dp(5),dp(18),dp(30));scroll.addView(body);
        root.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
        heading=stack(true);fill(heading,text(title,26,ink,true));add(body,heading,0);
    }
    void status(String message){ notice.setText(message);notice.setVisibility(message.isEmpty()?View.GONE:View.VISIBLE); }
    private void login(String address){
        configuring=false;
        if(account!=null)previous=host;
        account=null;stars=false;layout(previous!=null?"Agregar equipo":"Acceso privado");
        discoveryCard(java.util.Collections.emptySet());
        LinearLayout intro=card();gradient(intro);
        add(intro,text("Entra con tu cuenta de Tailscale",20,Color.WHITE,true),2);
        add(intro,text("1. Inicia sesión en la app Tailscale y activa la VPN.",15,0xffd0e9e4,false),8);
        add(intro,text("2. En la computadora, abre Kiwy Remote y autoriza este teléfono. En Mac usa Compartir esta Mac → Vincular dispositivo.",15,0xffd0e9e4,false),8);
        remember=new CheckBox(this);
        remember.setText("Recordar mi sesión en este teléfono");
        remember.setTextColor(Color.WHITE);
        remember.setButtonTintList(android.content.res.ColorStateList.valueOf(0xff86f1c5));
        remember.setChecked(true);add(intro,remember,10);
        add(intro,text("Al escanear, Kiwy verifica el permiso y agrega la computadora automáticamente.",14,0xffd0e9e4,false),4);
        add(intro,hero("Escanear QR","qr",()->startActivityForResult(new Intent(this,ScanActivity.class),8)),16);
        LinearLayout box=card();
        add(box,text("Enlace privado o nombre MagicDNS",16,ink,true),0);
        EditText url=addressField=new EditText(this);url.setSingleLine();url.setTextSize(15);url.setInputType(17);
        url.setHint("mi-pc.ejemplo.ts.net");url.setText(address);add(box,url,8);
        if(address.trim().isEmpty()){
            box.setVisibility(View.GONE);
            LinearLayout manual=stack(false);
            add(manual,button("Usar enlace en lugar del QR",false,()->{
                manual.setVisibility(View.GONE);
                box.setVisibility(View.VISIBLE);
                url.requestFocus();
            }),0);
            add(body,manual,14);
        }
        add(box,button("Continuar con Tailscale",true,()->access(url.getText().toString(),remember.isChecked(),true)),15);
        savedButtons(java.util.Collections.emptySet());
        add(body,text("El QR identifica la computadora. Tu cuenta de Tailscale y el permiso del equipo te dan acceso.",14,muted,false),18);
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
        if(busy)return;
        final String origin;
        try{origin=Address.normalize(address,prefs.getString("last",null));}
        catch(IllegalArgumentException invalid){status("El enlace no es válido. Escanea el QR de Kiwy Remote.");return;}
        String name=Address.windowsName(origin).split("[.]")[0];
        retry.setOnClickListener(v->{if(!busy)access(origin,account==null && remember!=null ? remember.isChecked() : keep,explicit);});
        pairing=true;
        if(remember!=null)remember.setEnabled(false);
        int check=generation+1;
        final class Selection {Host target; boolean persisted,restored;}
        Selection selected=new Selection();
        run((explicit?"Verificando el permiso de ":"Recuperando tu sesión en ")+name+"…",()->{
            Host target=selected.target=new Host(this,origin);
            JSONObject me;
            try{me=target.get("/kiwy/me");}
            catch(Host.Expired expired){me=new JSONObject();}
            selected.restored=me.optBoolean("authenticated");
            if(!selected.restored){
                stage(check,"Iniciando sesión con Tailscale…");
                me=target.post("/kiwy/login",new JSONObject().put("remember",keep));
            }
            if(!me.optBoolean("authenticated"))throw new IOException("No se pudo iniciar sesión.");
            stage(check,"Guardando "+name+"…");
            if(!keep)target.forgetSaved();
            Set<String> origins=new HashSet<>(prefs.getStringSet("computers",java.util.Collections.emptySet()));
            origins.add(origin);
            selected.persisted=prefs.edit().putStringSet("computers",origins).putString("last",origin)
                .putBoolean("resume/"+origin,keep && target.savedSession()).commit();
            return me;
        },result->{
            host=selected.target;stars=false;dashboard(result);
            if(!selected.persisted)status("Conectado. No se pudo guardar el equipo en el teléfono.");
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
                    JSONArray rows=active.optJSONArray("devices");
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
        run("Comprobando Kiwy Remote…",()->target.get("/kiwy/me"),result->{
            if(result.optBoolean("authenticated")){
                host=target;dashboard(result);
            }else {host=current;login(target.origin);}
        });
    }
    private void dashboard(JSONObject result){
        if(!result.optBoolean("authenticated")){account=null;login(host.origin);return;}
        if(!prefs.contains("quality") && prefs.contains("quality/"+host.origin))
            prefs.edit().putString("quality",prefs.getString("quality/"+host.origin,Quality.HIGH.name())).apply();
        prefs.edit().putString("last",host.origin).apply();
        previous=null;account=result;layout("Mis equipos");status("");
        Button addHost=button("Agregar",false,()->login(""));
        mark(addHost,"plus",green);addHost.setContentDescription("Agregar equipo");heading.addView(addHost);
        LinearLayout filters=stack(true);filters.setBackground(shape(0xffe2ece9,16));filters.setPadding(dp(4),dp(4),dp(4),dp(4));
        for(boolean favorites:new boolean[]{false,true}){
            Button filter=button(favorites?"Favoritos":"Todos",false,()->{stars=favorites;dashboard(account);});
            filter.setTextColor(stars==favorites?green:muted);filter.setSelected(stars==favorites);
            filter.setBackground(ripple(stars==favorites?Color.WHITE:0,13));filter.setMinHeight(dp(40));filter.setMinimumHeight(dp(40));
            filter.setPadding(dp(10),0,dp(10),0);fill(filters,filter);
        }
        body.removeView(heading);
        add(body,adaptive(heading,filters,10),0);
        JSONArray devices=result.optJSONArray("devices");int count=0;
        Set<String> added=saved(result);
        if(devices!=null)for(int i=0;i<devices.length();i++){
            JSONObject row=devices.optJSONObject(i);
            if(row!=null && row.optBoolean("host") && host.origin.equals(row.optString("url"))){
                if(added.add(deviceKey(row)))prefs.edit().putStringSet(scope(result),added).apply();
            }
        }
        Set<String> visible=new HashSet<>();
        if(devices!=null)for(int pass=0;pass<2;pass++)for(int i=0;i<devices.length();i++){
            JSONObject d=devices.optJSONObject(i);if(d==null || !added.contains(deviceKey(d)))continue;
            boolean favorite=d.optBoolean("favorite");
            if((stars && !favorite) || (pass==0)!=favorite)continue;
            visible.add(d.optString("url"));
            count++;LinearLayout box=card();gradient(box);
            LinearLayout top=stack(true);
            boolean online=d.optBoolean("online");
            int tone=online?0xff86f1c5:0xffcad9d9;
            TextView badge=text(online?"En línea":"Sin conexión",13,tone,true);
            mark(badge,"screen",tone);fill(top,badge);
            top.addView(icon(favorite?"saved":"star",favorite?"Quitar favorito":"Agregar favorito",favorite?0xffffdb87:Color.WHITE,
                ()->run("Guardando…",()->host.post("/kiwy/favorite",new JSONObject().put("id",d.getString("id")).put("enabled",!favorite)),this::dashboard)));
            top.addView(icon("more","Opciones de equipo",Color.WHITE,()->new AlertDialog.Builder(this)
                .setTitle(d.optString("name")).setItems(new String[]{"Quitar de mis equipos"},(dialog,index)->removeHost(d)).show()));
            LinearLayout details=stack(false),actions=stack(false);
            add(box,adaptive(details,actions,14),0);
            add(details,top,0);
            add(details,text(d.optString("name"),21,Color.WHITE,true),1);
            String os=d.optString("os");if(os.equalsIgnoreCase("macos"))os="macOS";
            add(details,text(os+"  ·  "+d.optString("ip"),14,0xffc4e0dc,false),4);
            if(d.optBoolean("host")){
                add(actions,hero("Conectar","connect",()->run("Preparando escritorio…",()->host.get("/api/status"),this::connect)),0);
                LinearLayout transfers=stack(true);
                String[] names={"Pasar datos","Portapapeles"};
                for(int j=0;j<2;j++){
                    if(j==1)transfers.addView(new Space(this),dp(7),1);
                    Button b=button(names[j],false,j==0?this::transferMenu:this::clipboard);
                    b.setTextSize(13);b.setTextColor(Color.WHITE);b.setBackground(ripple(0x1fffffff,13));
                    b.setPadding(dp(6),dp(6),dp(6),dp(6));mark(b,j==0?"send":"clipboard",Color.WHITE);fill(transfers,b);
                }
                add(actions,transfers,8);
                if("windows".equalsIgnoreCase(os))
                    add(actions,button("Entrar a Windows bloqueado",false,this::openWindows),8);
            }else if(online && !d.optBoolean("viewer") && !d.optString("url").isEmpty()){
                add(actions,hero("Seleccionar","connect",()->selectHost(d)),0);
            }else actions.setVisibility(View.GONE);
        }
        if(!stars){discoveryCard(visible);savedButtons(visible);}
        if(count==0)add(body,text(stars?"Toca la estrella de un equipo para verlo aquí.":"Agrega un equipo con su código QR.",15,muted,false),24);
    }
    void openWindows(){
        if(viewer!=null)end("Escritorio compartido desconectado.");
        if(account==null || host==null || windows!=null)return;
        run("Verificando la PC…",()->host.get("/kiwy/me"),info->{
            if(!info.optBoolean("authenticated")){login(host.origin);return;}
            JSONObject pc=info.optJSONArray("devices").optJSONObject(0);
            String pin=info.optString("windowsCertificate");
            if(pc==null || !pc.optBoolean("host") || !"windows".equalsIgnoreCase(pc.optString("os")) ||
                !pin.matches("[0-9A-F]{64}")){
                status("Necesitas Kiwy 0.5 en la PC, Escritorio remoto y autenticación de nivel de red. Vuelve a compartir.");return;
            }
            NativeDesktop.prompt(this,pc.optString("ip"),pin,Address.windowsName(host.origin));
        });
    }
    void showWindows(NativeDesktop desktop){
        discovery.stop();windows=desktop;root.removeAllViews();immersive(true);
        root.addView(desktop,new LinearLayout.LayoutParams(-1,0,1));
        notice=desktop.label;
    }
    void exitWindows(String message){
        if(windows==null)return;
        offer=null;NativeDesktop old=windows;windows=null;old.close();
        immersive(false);dashboard(account);status(message);
    }
    private IncomingFile offer,saving;
    private Host pickerHost;
    private final Runnable pickerExpired=()->{
        pickerHost=null;saving=null;
        if(viewer!=null)end("Selector cerrado por tiempo de espera.");
        if(windows!=null)exitWindows("Selector cerrado por tiempo de espera.");
    };
    void incoming(IncomingFile file){
        offer=file;
        Toast.makeText(this,"Archivo disponible en Atajos → Pasar datos",Toast.LENGTH_SHORT).show();
    }
    void transferMenu(){
        IncomingFile file=offer;
        String label=file==null?"Recibir archivo de la computadora":"Guardar "+file.name+" · "+android.text.format.Formatter.formatFileSize(this,file.bytes);
        new AlertDialog.Builder(this).setTitle("Pasar datos")
            .setItems(new String[]{"Enviar archivos a Descargas",label,"Texto y enlaces","Enviar carpeta como ZIP"},(d,i)->{
                if(i==0){file();return;}
                if(i==2){clipboard();return;}
                if(i==3){chooseDocument(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE),10);return;}
                if(file!=null){saveFile(file);return;}
                Host target=host;
                run("Consultando archivo copiado…",()->target.get("/api/clipboard-file"),item->{
                    if(target!=host)return;
                    try{saveFile(new IncomingFile(item.optString("token"),item.optString("name"),item.optLong("size")));}
                    catch(IllegalArgumentException e){status("Copia un archivo local en Finder o el Explorador.");}
                });
            }).show();
    }
    private void saveFile(IncomingFile file){
        saving=file;
        chooseDocument(new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/octet-stream").putExtra(Intent.EXTRA_TITLE,file.name),9);
    }
    private void chooseDocument(Intent intent,int code){
        pickerHost=host;root.removeCallbacks(pickerExpired);
        root.postDelayed(pickerExpired,120000);
        try{startActivityForResult(intent,code);}
        catch(ActivityNotFoundException e){pickerHost=null;root.removeCallbacks(pickerExpired);status("No hay selector de archivos.");}
    }
    private void file(){
        Intent picker=new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*").addCategory(Intent.CATEGORY_OPENABLE);
        chooseDocument(picker.putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true),7);
    }
    protected void onActivityResult(int code,int result,Intent data){
        super.onActivityResult(code,result,data);
        if(code==8 && result==RESULT_OK && data!=null){
            try{
                String link=Address.fromQR(data.getStringExtra("host"));
                access(link,remember==null || remember.isChecked(),true);
            }catch(IllegalArgumentException invalid){status("QR no válido.");}
            return;
        }
        if(code!=7 && code!=9 && code!=10)return;
        root.removeCallbacks(pickerExpired);
        Host selected=pickerHost;pickerHost=null;
        IncomingFile toSave=saving;saving=null;
        if(result!=RESULT_OK || data==null || selected==null || selected!=host)return;
        if(code!=7 && (data.getData()==null || !"content".equals(data.getData().getScheme())))return;
        if(!busy)Toast.makeText(this,code==9?"Recibiendo archivo…":"Enviando archivo…",Toast.LENGTH_LONG).show();
        if(code==10){
            run("Comprimiendo y enviando…",()->selected.uploadFolder(data.getData()),r->status("ZIP enviado a Descargas."));
        }else if(code==9 && toSave!=null && data.getData()!=null){
            run("Recibiendo archivo…",()->selected.download(toSave,data.getData()),r->{
                if(offer==toSave)offer=null;
                status("Guardado · "+toSave.name);
            });
        }else if(code==7){
            java.util.LinkedHashSet<android.net.Uri> files=new java.util.LinkedHashSet<>();
            if(data.getData()!=null)files.add(data.getData());
            if(data.getClipData()!=null)for(int i=0;i<data.getClipData().getItemCount();i++)files.add(data.getClipData().getItemAt(i).getUri());
            if(files.isEmpty() || files.stream().anyMatch(uri->uri==null || !"content".equals(uri.getScheme()))){status("Elige archivos del teléfono.");return;}
            run("Enviando a Descargas…",()->{
                int sent=0;
                for(android.net.Uri uri:files){
                    selected.upload(uri);sent++;
                }
                return new JSONObject().put("count",sent);
            },r->status("Enviados a Descargas · "+r.optInt("count")));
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
        String last=prefs.getString("last","");
        String legacy=prefs.getString("quality/"+last,Quality.HIGH.name());
        try{return Quality.valueOf(prefs.getString("quality",legacy));}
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
            TextView label=text(PointerDesign.LABELS[i],14,green,true);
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
            GradientDrawable bg=shape(i==selected?mint:0xffedf3f2,15);
            if(i==selected)bg.setStroke(dp(2),green);
            tiles[i].setBackground(bg);tiles[i].setSelected(i==selected);
        }
    }
    private final Updates updates=new Updates();
    private void settings(){
        configuring=true;layout("Configuración");
        try{
            String installed=getPackageManager().getPackageInfo(getPackageName(),0).versionName;
            add(body,text("Kiwy Remote Prueba · Android "+installed,15,muted,true),8);
        }catch(android.content.pm.PackageManager.NameNotFoundException ignored){}
        add(body,button("Buscar actualizaciones",false,()->updates.check(this,true)),8);
        LinearLayout qualityCard=card();
        add(qualityCard,text("Calidad de imagen",18,ink,true),0);
        add(qualityCard,text("Se aplica a la próxima conexión en cualquier equipo.",14,muted,false),3);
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
            if(id>0)prefs.edit().putString("quality",Quality.values()[id-1].name()).apply();
        });
        cursorSettings();
        LinearLayout commands=card();
        add(commands,text("Atajos de la pestaña",18,ink,true),0);
        add(commands,text("Elige de 1 a 6 por sistema. La pestaña se oculta tras 4 segundos sin uso.",14,muted,false),4);
        for(boolean mac:new boolean[]{true,false}){
            LinearLayout row=stack(true);row.setPadding(dp(10),dp(12),dp(10),dp(12));row.setBackground(ripple(0xffedf6f3,15));
            LinearLayout content=stack(false);fill(row,content);
            add(content,text(mac?"macOS":"Windows",16,green,true),0);
            TextView sample=text(summary(mac),13,muted,false);add(content,sample,3);
            ImageView arrow=new ImageView(this);arrow.setImageDrawable(new Glyph("next",green,dp(22)));row.addView(arrow);
            row.setContentDescription(mac?"Editar atajos de macOS":"Editar atajos de Windows");
            row.setOnClickListener(v->shortcuts(mac,sample));add(commands,row,10);
        }
        if(account!=null){
            LinearLayout profile=card();add(profile,text("Cuenta de Tailscale",17,ink,true),0);
            add(profile,text(account.optString("login")+"  ·  "+account.optString("tailnet"),14,muted,false),5);
            add(profile,button("Cerrar sesión",false,()->run("Cerrando…",()->host.post("/kiwy/logout",new JSONObject()),
                ignored->{
                    prefs.edit().putBoolean("resume/"+host.origin,false).apply();
                    configuring=false;previous=null;account=null;login("");status("Sesión cerrada.");
                })),10);
        }
    }
    private void connect(JSONObject info){
        if(!info.optBoolean("screenRecording",true)){status("En la Mac, permite la grabación de pantalla para Kiwy Remote.");return;}
        JSONArray displays=info.optJSONArray("displays");
        if(displays==null || displays.length()==0){status("No hay una pantalla disponible.");return;}
        JSONObject display=displays.optJSONObject(0);
        String id=display.optString("id");
        viewer=new Viewer(this,host,id,"macos".equalsIgnoreCase(info.optString("platform")),info.optBoolean("accessibility",true),
            quality(),display.optInt("pixelWidth",display.optInt("width")),display.optInt("pixelHeight",display.optInt("height")));
        discovery.stop();root.removeAllViews();root.setBackgroundColor(0xff071519);
        immersive(true);
        FrameLayout canvas=new FrameLayout(this);canvas.setMotionEventSplittingEnabled(false);
        root.addView(canvas,new LinearLayout.LayoutParams(-1,0,1));
        canvas.addView(viewer.stage,-1,-1);
        notice=text("",13,0xffa4ffda,true);notice.setBackground(shape(0xe6112830,14));
        notice.setPadding(dp(12),dp(6),dp(12),dp(6));notice.setGravity(Gravity.CENTER);
        FrameLayout.LayoutParams params=new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER_HORIZONTAL|Gravity.TOP);
        params.topMargin=dp(8);canvas.addView(notice,params);status("Conectando…");
        sheet=new ShortcutSheet(this,viewer,info.optBoolean("remoteUnlock",false));canvas.addView(sheet,-1,-1);
        viewer.start();
    }
    void videoReady(boolean control){
        if(!control){status("Solo vista · Activa Accesibilidad en la Mac");return;}
        status("");
    }
    void end(String message){
        if(viewer==null)return;
        offer=null;Viewer old=viewer;viewer=null;sheet=null;old.stage.hideKeyboard();old.close();
        immersive(false);dashboard(account);status(message);
    }
    private void goBack(){
        if(pairing){status("Verificando el equipo… Espera a que termine la conexión.");return;}
        if(windows!=null){
            if(windows.stage.keyboard)windows.stage.hideKeyboard();else exitWindows("Sesión de Windows desconectada.");
        }else if(configuring){
            configuring=false;
            if(account==null)login(addressField==null?"":addressField.getText().toString());
            else dashboard(account);
        }else if(sheet!=null && sheet.expanded())sheet.collapse();
        else if(viewer!=null && viewer.stage.keyboard)viewer.stage.hideKeyboard();
        else if(viewer!=null)end("Desconectado.");
        else if(previous!=null)backToHost();
        else super.onBackPressed();
    }
    @Override public void onBackPressed(){goBack();}
    @Override protected void onStop(){super.onStop();if(windows!=null && pickerHost==null)exitWindows("Se cerró la conexión de Windows al salir.");if(viewer!=null && pickerHost==null)end("Escritorio desconectado al salir de la app.");}
    @Override protected void onDestroy(){discovery.close();if(waiting!=null)root.removeCallbacks(waiting);root.removeCallbacks(pickerExpired);generation++;if(windows!=null)windows.close();if(viewer!=null)viewer.close();io.shutdown();super.onDestroy();}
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
        if(progress!=null)progress.setVisibility(View.GONE);
        if(pairing && remember!=null)remember.setEnabled(true);
        pairing=false;
    }
    private void run(String label,Request work,Result success){
        if(busy)return;
        busy=true;status(label);int check=++generation;
        retry.setVisibility(View.GONE);
        progress.setVisibility(View.VISIBLE);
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
                boolean connecting=pairing;
                complete();
                if(connecting)retry.setVisibility(View.VISIBLE);
                else if(e instanceof Host.Expired){
                    if(viewer!=null)end("");
                    if(windows!=null)exitWindows("");
                    login(host.origin);
                }
                status(message(e));
            });}
        });
    }
}
