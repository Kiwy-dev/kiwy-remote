package dev.kiwy.remote;

import android.app.*;
import android.graphics.Typeface;
import android.os.*;
import android.text.InputType;
import android.view.*;
import android.widget.*;
import static dev.kiwy.remote.PairAPI.*;
import java.net.URI;
import java.util.concurrent.*;
import java.util.function.Consumer;
import org.json.JSONObject;

/** One-use native viewer. Invitations and credentials never enter preferences or saved state. */
public final class PairingActivity extends Activity {
    private final Handler main=new Handler(Looper.getMainLooper());
    private final ExecutorService io=Executors.newSingleThreadExecutor();
    private LinearLayout root,form;
    private KiwyTheme theme;
    private ScrollView scroll;
    private TextView notice,comparison;
    private EditText server,pin,alias;
    private Button approve,leave;
    private ViewerPanel panel;
    private String origin,token,check,peer,platform;
    private boolean active,confirming,confirmed;
    private int generation;
    private PairingViewer viewer;
    private int dp(int n){return Math.round(n*getResources().getDisplayMetrics().density);}
    private void add(LinearLayout target,View view,int margin){
        LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);
        lp.topMargin=dp(margin);target.addView(view,lp);
    }
    private TextView label(String text,int size,boolean bold){
        TextView v=new TextView(this);v.setText(text);v.setTextSize(size);v.setTextColor(theme.ink);
        if(bold)v.setTypeface(Typeface.DEFAULT_BOLD);
        return v;
    }
    private Button button(String text,boolean primary,Runnable action){
        Button b=new Button(this);b.setText(text);b.setAllCaps(false);b.setTextSize(16);b.setMinHeight(dp(50));
        b.setBackgroundTintList(android.content.res.ColorStateList.valueOf(primary?theme.accent:theme.secondary));
        b.setTextColor(primary?theme.onAccent:theme.ink);b.setOnClickListener(v->action.run());return b;
    }
    private EditText field(String title,String hint,int input){
        TextView label=label(title,15,true);add(form,label,14);
        EditText e=new EditText(this);e.setId(View.generateViewId());label.setLabelFor(e.getId());
        e.setInputType(input);e.setHint(hint);e.setSingleLine(true);e.setSaveEnabled(false);
        e.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        e.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        e.setMinHeight(dp(48));e.setTextColor(theme.ink);e.setHintTextColor(theme.muted);add(form,e,2);return e;
    }
    @Override public void onCreate(Bundle b){
        super.onCreate(b);theme=new KiwyTheme(this);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        root=new LinearLayout(this);root.setBackgroundColor(theme.page);root.setOrientation(LinearLayout.VERTICAL);
        root.setOnApplyWindowInsetsListener((v,in)->ViewerPanel.insets(v,in,panel));
        setContentView(root);
        scroll=new ScrollView(this);root.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
        LinearLayout content=new LinearLayout(this);content.setOrientation(LinearLayout.VERTICAL);scroll.addView(content);
        TextView heading=label("Asistencia temporal",26,true);heading.setAccessibilityHeading(true);add(content,heading,6);
        form=new LinearLayout(this);form.setOrientation(LinearLayout.VERTICAL);add(content,form,8);
        add(form,label("Escanea el QR del otro equipo o usa su servidor y los 12 dígitos. Verás la pantalla. Para controlarla, la otra persona debe darte permiso durante la sesión.",16,false),0);
        add(form,button("Escanear invitación",false,()->ScanActivity.requestPairing(this)),12);
        server=field("Servidor o invitación","https://…",InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);
        pin=field("Código si usas la dirección del servidor","12 dígitos",InputType.TYPE_CLASS_NUMBER);
        alias=field("Tu nombre en la otra pantalla","Nombre del equipo",InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        alias.setText("Android");
        add(form,button("Revisar invitación",true,this::join),12);
        comparison=label("",24,true);comparison.setTextColor(theme.accent);add(content,comparison,12);
        approve=button("Los seis números coinciden",true,()->{confirming=true;approve.setVisibility(View.GONE);status("Confirmando…");});
        add(content,approve,10);approve.setVisibility(View.GONE);
        notice=label("",16,false);notice.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        add(root,notice,4);
        leave=button("Volver",false,()->{if(active)stop("Asistencia finalizada.");else finish();});
        add(root,leave,4);
    }
    @Override protected void onActivityResult(int req,int result,android.content.Intent data){
        super.onActivityResult(req,result,data);
        if(req==8 && result==RESULT_OK && data!=null && !active){
            try{server.setText(Address.pairingQR(data.getStringExtra("host")));pin.setText("");join();}
            catch(RuntimeException e){status("QR no válido. Usa una invitación de Asistencia sin VPN.");}
        }
    }
    private void status(String text){
        if(!text.contentEquals(notice.getText())){
            notice.setText(text);
            if(panel!=null)panel.status(text);
        }
    }
    @Override public void onBackPressed(){
        if(panel!=null && panel.expanded())panel.collapse();
        else if(viewer!=null)stop("Asistencia finalizada.");
        else super.onBackPressed();
    }
    @Override public void onWindowFocusChanged(boolean focus){
        super.onWindowFocusChanged(focus);
        if(!focus && viewer!=null)viewer.release();
    }
    private void join(){
        if(active)return;
        String raw=server.getText().toString().trim(),name=alias.getText().toString().trim();
        if(name.isEmpty() || name.length()>40){alias.setError("Elige un nombre de hasta 40 caracteres.");return;}
        final String host,code;
        try{
            if(raw.length()>350 || !raw.matches("https://[A-Za-z0-9.-]+(:[0-9]{1,5})?/?(#kiwy=[A-Za-z0-9_-]{32})?"))throw new IllegalArgumentException();
            URI uri=URI.create(raw);
            if(uri.getHost()==null || uri.getPort()==0 || uri.getPort()>65535)throw new IllegalArgumentException();
            host="https://"+uri.getRawAuthority();
            code=uri.getRawFragment()==null?pin.getText().toString().trim():uri.getRawFragment().substring(5);
            if(uri.getRawFragment()==null && !code.matches("[0-9]{12}")){pin.setError("Escribe los 12 dígitos.");return;}
        }catch(RuntimeException bad){server.setError("Pega la invitación o escribe el servidor HTTPS de Kiwy.");return;}
        new AlertDialog.Builder(this).setTitle("¿Confías en este servidor?")
            .setMessage(host+"\n\nComprueba el dominio con la otra persona. El servidor verá tu nombre y datos de conexión. Al salir de Kiwy se cerrará la asistencia.")
            .setNegativeButton("Cancelar",null).setPositiveButton("Unirme",(d,w)->{
                generation++;active=true;origin=host;server.setText(host);pin.setText("");
                form.setVisibility(View.GONE);leave.setText("Salir de la asistencia");status("Buscando la invitación…");
                post("join",json("name",name,"platform","android","code",code,"control",true),reply->{
                    token=reply.optString("token");
                    if(!token.matches("[A-Za-z0-9_-]{43}")){token=null;stop("Respuesta del servidor no válida.");return;}
                    poll();
                });
            }).show();
    }
    private void poll(){
        if(!active)return;
        boolean send=confirming && !confirmed;
        post(send?"approve":"state",json("received",viewer!=null),s->{
            String other=s.optString("peer"),digits=s.optString("check"),phase=s.optString("status");
            if(send)confirmed=true;
            if(!digits.matches("[0-9]{6}") || other.isEmpty() || other.length()>64 || other.matches("(?s).*[\\p{Cc}\\p{Cf}].*") ||
               !(phase.equals("verify") || phase.equals("ready")) || (!phase.equals("ready") && s.optLong("expires")<=System.currentTimeMillis()/1000) ||
               (check!=null && (!check.equals(digits) || !peer.equals(other) || !platform.equals(s.optString("peerPlatform"))))){
                stop("La sesión venció o cambió de equipo. Vuelve a vincularlo.");return;
            }
            if(check==null){
                check=digits;peer=other;platform=s.optString("peerPlatform");
                comparison.setText(other+"\n"+digits.replace("", " ").trim());
                approve.setVisibility(View.VISIBLE);status("Compara los seis dígitos con la otra persona antes de confirmar.");
            }
            if(viewer!=null)viewer.peerControl(s.optBoolean("peerControl",false));
            if(confirmed && viewer==null){
                if(!phase.equals("ready"))status("Esperando la confirmación del otro equipo…");
                else if(!platform.matches("macos|windows|android"))status("Este equipo no puede compartir imagen.");
                else if(s.optString("sdp").isEmpty())status("Vinculación lista. Espera a que el otro equipo comparta su pantalla.");
                else{
                    scroll.setVisibility(View.GONE);
                    notice.setVisibility(View.GONE);leave.setVisibility(View.GONE);
                    viewer=new PairingViewer(this,this::status,()->stop(notice.getText().toString()),
                        enabled->{if(panel!=null)panel.controls(enabled);},s.optBoolean("peerControl",false),"android".equals(platform));
                    panel=new ViewerPanel(this,viewer,platform,()->stop("Asistencia finalizada."),null,false,null);
                    root.addView(panel,new LinearLayout.LayoutParams(-1,0,1));
                    ViewerPanel.immersive(root,true);
                    viewer.receive(s.optString("sdp"),s.optJSONArray("ice"),answer->
                        post("signal",json("type","answer","sdp",answer),ok->{if(!ok.optBoolean("ok"))stop("No se pudo enviar la respuesta.");}));
                }
            }
            if(active)main.postDelayed(this::poll,1500);
        });
    }
    private void post(String path,JSONObject body,Consumer<JSONObject> action){
        final int run=generation;String host=origin,key=token;
        io.execute(()->{
            try{
                JSONObject result=request(host,path,key,body);
                main.post(()->{
                    if(run==generation)action.accept(result);
                    else if("join".equals(path))revoke(host,result.optString("token"));
                });
            }catch(Exception e){
                String error=e.getMessage();
                main.post(()->{if(run==generation)stop("404".equals(error)||"401".equals(error)?
                    "La invitación venció o el otro equipo salió.":"429".equals(error)?"Espera un minuto antes de volver a intentar.":
                    "No se pudo conectar. Verifica la dirección HTTPS y tu red.");});
            }
        });
    }
    private void stop(String reason){
        active=false;generation++;main.removeCallbacksAndMessages(null);
        if(viewer!=null){
            viewer.close();root.removeView(panel);viewer=null;panel=null;
            ViewerPanel.immersive(root,false);
        }
        revoke(origin,token);origin=token=check=peer=platform=null;confirming=confirmed=false;
        notice.setVisibility(View.VISIBLE);leave.setVisibility(View.VISIBLE);
        comparison.setText("");approve.setVisibility(View.GONE);leave.setText("Volver");
        scroll.setVisibility(View.VISIBLE);form.setVisibility(View.VISIBLE);status(reason);
    }
    @Override protected void onStop(){
        if(active)stop("Asistencia cerrada al salir de Kiwy.");
        super.onStop();
    }
    @Override protected void onDestroy(){io.shutdown();super.onDestroy();}
}
