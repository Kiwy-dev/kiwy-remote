package dev.kiwy.remote;

import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.media.projection.*;
import android.os.*;
import android.view.*;
import android.widget.*;
import com.google.zxing.BarcodeFormat;
import com.google.zxing.qrcode.QRCodeWriter;
import java.net.URI;

/** The local owner always chooses what to share after both confirmations. */
public final class ShareActivity extends Activity {
    private KiwyTheme theme;
    private LinearLayout content;
    private TextView state;
    private Button stop;
    private EditText address,name;
    private ShareSession room;
    private boolean input,direct,explicitStop;
    private int dp(int n){return Math.round(n*getResources().getDisplayMetrics().density);}
    private void add(LinearLayout parent,View v,int pad){
        LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(-1,-2);
        params.topMargin=dp(pad);parent.addView(v,params);
    }
    private TextView text(String value,int size,boolean title){
        TextView v=new TextView(this);v.setTextSize(size);v.setTextColor(title?theme.ink:theme.muted);
        if(title)v.setTypeface(Typeface.DEFAULT_BOLD);
        v.setText(value);v.setLineSpacing(dp(1),1);return v;
    }
    private Button button(String label,boolean primary,Runnable run){
        Button b=new Button(this);b.setMinHeight(dp(50));b.setAllCaps(false);b.setText(label);b.setTextSize(16);
        b.setTextColor(primary?theme.onAccent:theme.ink);
        b.setBackgroundTintList(android.content.res.ColorStateList.valueOf(primary?theme.accent:theme.secondary));
        b.setOnClickListener(v->run.run());return b;
    }
    private EditText field(String title,String hint,int type){
        EditText value=new EditText(this);value.setId(View.generateViewId());value.setSaveEnabled(false);
        TextView label=text(title,16,true);label.setLabelFor(value.getId());add(content,label,16);
        value.setInputType(type);value.setSingleLine(true);value.setMinHeight(dp(48));
        value.setHint(hint);value.setHintTextColor(theme.muted);value.setTextColor(theme.ink);
        value.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        add(content,value,2);return value;
    }
    @Override public void onCreate(Bundle saved){
        super.onCreate(saved);theme=new KiwyTheme(this);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        LinearLayout root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(theme.page);
        root.setOnApplyWindowInsetsListener((v,i)->{
            v.setPadding(dp(20)+i.getSystemWindowInsetLeft(),dp(10)+i.getSystemWindowInsetTop(),
                dp(20)+i.getSystemWindowInsetRight(),dp(10)+i.getSystemWindowInsetBottom());return i;
        });
        setContentView(root);
        ScrollView scroll=new ScrollView(this);root.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
        LinearLayout box=new LinearLayout(this);box.setOrientation(LinearLayout.VERTICAL);scroll.addView(box);
        TextView h=text("Compartir este Android",24,true);h.setAccessibilityHeading(true);add(box,h,4);
        state=text("",16,false);state.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);add(box,state,9);
        content=new LinearLayout(this);content.setOrientation(LinearLayout.VERTICAL);add(box,content,10);
        stop=button("Volver",false,()->{if(room==null)finish();else{explicitStop=true;room.stop("Asistencia finalizada.");}});add(root,stop,6);
        direct=getIntent().getBooleanExtra("direct",false);
        room=ShareSession.current;
        if(direct && (room==null || room.origin!=null)){finish();return;}
        if(room!=null)direct=room.origin==null;
        if(room!=null)room.ui=this::render;
        render(room==null?"Vincula un equipo con un QR de un solo uso. Tú decides si solo ve la pantalla o también usa gestos.":room.message);
    }
    private void render(String reason){
        if(isFinishing())return;
        content.removeAllViews();
        if(room!=ShareSession.current)room=null;
        if(direct && room==null){finish();return;}
        state.setText(reason);stop.setText(room==null?"Volver":room.directParallel?"Detener pantalla":"Terminar sesión");
        if(room==null){
            address=field("Servidor de vinculación","https://…",17);
            name=field("Tu nombre en el otro equipo","Android",1);name.setText("Android");
            add(content,text("Usa el mismo servidor HTTPS en ambos equipos. No necesitas Tailscale. La invitación vence en 3 minutos. Puedes terminar la sesión cuando quieras.",15,false),10);
            add(content,button("Crear invitación",true,this::create),14);
        }else if(room.sharing){
            if(room.control)add(content,button("Retirar control",true,room::revokeControl),8);
            if(room.isDirect() && room.directParallel){
                add(content,button("Volver a archivos",false,this::finish),8);
                add(content,text("Para enviar o recibir archivos sin cortar la pantalla, toca «Volver a archivos» y mantén Kiwy visible para confirmar cada transferencia.",15,false),10);
            }
            add(content,text("La pantalla de Kiwy está protegida y puede verse negra. Abre la aplicación que quieras mostrar. Para salir, toca Detener en la notificación de Kiwy.",16,false),10);
            if(room.control)add(content,new GestureGuide.Panel(this,theme,true),10);
        }else if(room.pin!=null){
            add(content,text(room.origin,16,true),4);
            add(content,text(room.pin,26,true),6);
            try{
                int size=dp(205);
                com.google.zxing.common.BitMatrix qr=new QRCodeWriter().encode(room.origin+"/#kiwy="+room.invite,BarcodeFormat.QR_CODE,size,size);
                Bitmap image=Bitmap.createBitmap(qr.getWidth(),qr.getHeight(),Bitmap.Config.ARGB_8888);
                int[] pixels=new int[qr.getWidth()*qr.getHeight()];
                for(int y=0;y<qr.getHeight();y++)for(int x=0;x<qr.getWidth();x++)pixels[y*qr.getWidth()+x]=qr.get(x,y)?Color.BLACK:Color.WHITE;
                image.setPixels(pixels,0,qr.getWidth(),0,0,qr.getWidth(),qr.getHeight());
                ImageView view=new ImageView(this);view.setImageBitmap(image);view.setContentDescription("Invitación QR equivalente a los 12 dígitos");
                content.addView(view,new LinearLayout.LayoutParams(-1,size));
            }catch(Exception unavailable){add(content,text("Usa el código en lugar del QR.",15,false),5);}
        }else if(room.ready){
            if(room.starting)return;
            add(content,text("Con "+room.peer,19,true),2);
            add(content,text("Android pedirá permiso para compartir la pantalla. Puedes detener la transmisión desde la notificación de Kiwy o bloqueando el teléfono.",15,false),8);
            add(content,button("Solo ver",true,()->prepare(false)),10);
            if(room.canControl){
                add(content,text("Control opcional",18,true),14);
                add(content,text("Admite toques y deslizamientos en pantalla completa. El teclado remoto no está disponible. Cierra contenido privado antes de compartir.",15,false),6);
                boolean enabled=AttendedGestures.available();
                add(content,text(enabled?"Gestos activos · Falta autorizar esta sesión.":"En Accesibilidad, activa «"+GestureGuide.label(this)+"».",15,true),10);
                add(content,button(enabled?"Ver y controlar…":"Configurar gestos…",false,this::permission),8);
            }
        }else if(room.check!=null && !room.approved){
            add(content,text(room.peer,18,true),4);
            add(content,text(room.check.replace(""," ").trim(),28,true),6);
            add(content,button("Los seis dígitos coinciden",true,room::confirm),12);
        }
    }
    private void create(){
        String host=address.getText().toString().trim().replaceFirst("/$","");
        try{
            URI uri=URI.create(host);
            if(host.length()>300 || !host.matches("https://[a-zA-Z0-9.-]+(:[0-9]{1,5})?") ||
               uri.getHost()==null || uri.getPort()==0 || uri.getPort()>65535)throw new IllegalArgumentException();
        }catch(Exception e){address.setError("Escribe la dirección HTTPS del servidor de Kiwy.");return;}
        String peer=name.getText().toString().trim();
        if(peer.isEmpty() || peer.length()>40){name.setError("Elige un nombre de hasta 40 caracteres.");return;}
        if(ShareSession.current!=null)return;
        new AlertDialog.Builder(this).setTitle("¿Confías en este servidor?").setMessage(host+"\n\nRecibirá tu nombre y datos de conexión. Comprueba el dominio antes de continuar.")
            .setNegativeButton("Cancelar",null).setPositiveButton("Crear",(d,i)->{
                room=new ShareSession(host);room.ui=this::render;room.start(peer);
            }).show();
    }
    private void permission(){
        if(!AttendedGestures.available()){GestureGuide.show(this);return;}
        new AlertDialog.Builder(this).setTitle("¿Autorizar gestos en esta sesión?")
            .setMessage("El otro equipo verá la pantalla completa y podrá tocar y deslizar en tus apps usando tus permisos. Kiwy usa el nombre de la app activa para evitar los controles del sistema. No lee el texto de tus ventanas.\n\nPara cortar el acceso, toca Retirar control en Kiwy o Detener en la notificación.")
            .setNegativeButton("Cancelar",null).setPositiveButton("Permitir esta vez",(d,i)->prepare(true)).show();
    }
    private void prepare(boolean control){
        if(room==null || room!=ShareSession.current || !room.ready || room.starting)return;
        input=control;
        if(Build.VERSION.SDK_INT>=33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED){
            new AlertDialog.Builder(this).setTitle("Mantén visible el botón Detener")
                .setMessage("La notificación indica que compartes pantalla. En el siguiente aviso permite las notificaciones de Kiwy. Puedes revocar este permiso desde Ajustes → Apps → Kiwy Remote → Notificaciones.")
                .setNegativeButton("Cancelar",null).setPositiveButton("Continuar",(d,i)->requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS},10)).show();
        }else capture();
    }
    @Override public void onRequestPermissionsResult(int code,String[] permissions,int[] results){
        super.onRequestPermissionsResult(code,permissions,results);
        if(code==10 && results.length>0 && results[0]==PackageManager.PERMISSION_GRANTED)capture();
        else state.setText("Habilita Notificaciones en Ajustes → Apps → Kiwy Remote para mantener visible Detener.");
    }
    private void capture(){
        if(room==null || room!=ShareSession.current || !room.ready || room.starting)return;
        NotificationManager notifications=getSystemService(NotificationManager.class);
        NotificationChannel alerts=notifications.getNotificationChannel("kiwy.assistance");
        if(!notifications.areNotificationsEnabled() || (alerts!=null && alerts.getImportance()==NotificationManager.IMPORTANCE_NONE)){
            state.setText("Activa las notificaciones de Kiwy Remote en Ajustes → Apps → Notificaciones.");return;
        }
        MediaProjectionManager projection=getSystemService(MediaProjectionManager.class);
        Intent request=input && Build.VERSION.SDK_INT>=34 ?
            projection.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay()):projection.createScreenCaptureIntent();
        startActivityForResult(request,11);
    }
    @Override protected void onActivityResult(int code,int result,Intent data){
        super.onActivityResult(code,result,data);
        if(code!=11 || room==null || room!=ShareSession.current || !room.ready || room.starting)return;
        if(result!=RESULT_OK || data==null){state.setText("Cancelaste el permiso. Tu pantalla sigue privada.");return;}
        room.starting=true;
        try{startForegroundService(new Intent(this,ShareProjection.class).putExtra("projection",data).putExtra("control",input));}
        catch(RuntimeException e){room.stop("Android impidió iniciar la pantalla compartida. Vuelve a intentarlo.");}
    }
    @Override protected void onResume(){
        super.onResume();
        if(direct && (room==null || room!=ShareSession.current)){finish();return;}
        if(room!=null && (room.sharing || (room.ready && !room.starting)))render(room.message);
    }
    @Override protected void onDestroy(){
        if(room!=null){
            room.ui=null;
            boolean keep=DirectParallelPolicy.shouldKeepShareSessionOnFinish(
                room.isDirect(),room.directParallel,room.sharing,explicitStop);
            if(isFinishing() && !keep)room.stop("Sesión finalizada.");
        }
        super.onDestroy();
    }
}
