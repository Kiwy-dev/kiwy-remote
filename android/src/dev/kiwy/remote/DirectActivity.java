package dev.kiwy.remote;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.hardware.display.DisplayManager;
import android.net.Uri;
import android.os.*;
import android.text.InputFilter;
import android.text.InputType;
import android.view.*;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;
import com.google.zxing.BarcodeFormat;
import com.google.zxing.qrcode.QRCodeWriter;
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel;
import com.google.zxing.EncodeHintType;
import java.util.Collections;
import java.util.ArrayList;
import org.json.JSONObject;
import static dev.kiwy.remote.PairAPI.json;

/** One ephemeral, mutually confirmed peer. All activity results belong to this session only. */
public final class DirectActivity extends Activity implements DirectLink.Listener,DirectTransfer.Listener {
    private static final int SCAN=8,OPEN=41,SAVE=42;
    KiwyTheme theme;
    private LinearLayout root,content;
    private ScrollView scroll;
    private TextView notice,automatic;
    private Button exit;
    private CheckBox stun;
    private EditText field;
    DirectLink link;
    private DirectTransfer transfer;
    private PairingViewer viewer;
    private ShareSession sharing;
    private String peerPlatform;
    boolean active;
    private boolean answerMode,selecting,finishing,mediaRequested;
    private QuickLobby quick;
    private boolean startQuick,userLeaving;
    LinearLayout body(){return content;}
    void receiving(){exit.setVisibility(View.GONE);}
    private ViewerPanel panel;
    private VideoProfile profile=VideoProfile.AUTO,pendingVideo;
    private int videoSerial,hostLimit=60,viewerLimit=60;
    private VideoProfile preferredVideo=VideoProfile.AUTO,pendingPreference;
    private boolean limitsChangedDuringRequest,waitingForVideo;
    private DisplayManager displays;
    private final Runnable refreshLimit=this::displayChanged;
    private final DisplayManager.DisplayListener displayListener=new DisplayManager.DisplayListener(){
        public void onDisplayAdded(int id){onDisplayChanged(id);}
        public void onDisplayRemoved(int id){onDisplayChanged(id);}
        public void onDisplayChanged(int id){
            if(displays==null)return;
            root.removeCallbacks(refreshLimit);
            root.postDelayed(refreshLimit,500);
        }
    };
    private void watchDisplay(){
        if(displays!=null || !link.videoSettings())return;
        displays=getSystemService(DisplayManager.class);
        if(displays!=null)displays.registerDisplayListener(displayListener,new Handler(Looper.getMainLooper()));
    }
    private int displayLimit(){
        Display display=panel==null?null:panel.getDisplay();
        if(display==null && displays!=null)display=displays.getDisplay(Display.DEFAULT_DISPLAY);
        if(display==null)return 60;
        // An adaptive panel may idle at 60. Read seamless options without requesting a mode switch.
        float[] alternatives=Build.VERSION.SDK_INT>=31?display.getMode().getAlternativeRefreshRates():null;
        return VideoProfile.displayLimit(display.getRefreshRate(),alternatives);
    }
    private void displayChanged(){
        if(!available() || displays==null)return;
        int limit=displayLimit();
        if(link.host){
            if(link.extendedFPS() && sharing!=null && hostLimit!=limit){
                hostLimit=limit;
                VideoProfile reduced=profile.limited(limit);
                if(profile.rate>limit && sharing.directVideo(reduced))profile=reduced;
                link.send(json("t","videoLimits","maxFPS",limit));
            }
        }else if(viewer!=null && viewerLimit!=limit){
            viewerLimit=limit;
            adaptVideo();
        }
    }
    private int fpsLimit(){return Math.min(viewerLimit,hostLimit);}
    private void adaptVideo(){
        if(panel==null || !available() || !link.videoSettings())return;
        panel.setFPSLimit(fpsLimit());
        if(waitingForVideo){limitsChangedDuringRequest=true;return;}
        if(pendingVideo!=null || !preferredVideo.limited(fpsLimit()).wire().equals(profile.wire()))
            sendVideo(preferredVideo,false);
    }
    private final Runnable videoTimeout=()->{
        if(panel==null || pendingVideo==null)return;
        // Unlock the menu but accept a late reply until the next request supersedes it.
        waitingForVideo=false;
        panel.showProfile(profile,false);
        panel.status("El equipo no confirmó la calidad. Puedes volver a intentarlo.");
        if(limitsChangedDuringRequest)adaptVideo();
    };
    private void requestVideo(VideoProfile next,boolean editingSize){
        sendVideo(preferredVideo.edited(next,editingSize,profile,fpsLimit()),true);
    }
    private void sendVideo(VideoProfile desired,boolean remember){
        if(viewer==null || panel==null || !available() || !link.videoSettings())return;
        VideoProfile next=desired.limited(fpsLimit());
        panel.removeCallbacks(videoTimeout);
        if(!link.send(json("t","videoConfig","n",++videoSerial,"profile",next.wire())))return;
        waitingForVideo=true;limitsChangedDuringRequest=false;
        pendingPreference=remember?desired:null;
        pendingVideo=next;panel.showProfile(next,true);panel.postDelayed(videoTimeout,8000);
    }
    private void finishVideo(boolean applied,VideoProfile actual){
        if(panel==null || pendingVideo==null)return;
        panel.removeCallbacks(videoTimeout);
        if(actual!=null)profile=actual;
        if(applied && actual!=null && actual.wire().equals(pendingVideo.wire())){
            if(pendingPreference!=null){
                preferredVideo=pendingPreference;
                if(quick!=null)quick.rememberVideo(preferredVideo);
            }
        }else panel.status("No se confirmó la calidad. Vuelve a intentarlo.");
        waitingForVideo=false;pendingVideo=pendingPreference=null;panel.showProfile(profile,false);
        if(limitsChangedDuringRequest){limitsChangedDuringRequest=false;adaptVideo();}
    }
    private DirectTransfer selected;
    private Intent pendingPicker;
    private int pickerRequest;
    private boolean pickerOpen;
    private AlertDialog pinDialog;
    int dp(int unit){return Math.round(unit*getResources().getDisplayMetrics().density);}
    void add(View v,int pad){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.topMargin=dp(pad);
        content.addView(v,p);
    }
    TextView label(String value,int size,boolean bold){
        TextView v=new TextView(this);v.setText(value);v.setTextSize(size);v.setTextColor(bold?theme.ink:theme.muted);
        v.setLineSpacing(dp(2),1);
        if(bold)v.setTypeface(Typeface.DEFAULT_BOLD);
        return v;
    }
    private Button button(String title,boolean primary,Runnable action){
        Button b=new Button(this);b.setText(title);b.setAllCaps(false);b.setTextSize(16);b.setMinHeight(dp(52));
        b.setTextColor(primary?theme.onAccent:theme.ink);
        b.setBackgroundTintList(android.content.res.ColorStateList.valueOf(primary?theme.accent:theme.secondary));
        b.setOnClickListener(v->action.run());return b;
    }
    void action(String title,boolean primary,Runnable click){add(button(title,primary,click),8);}
    void paragraph(String value){add(label(value,16,false),8);}
    void page(String title){
        getSystemService(InputMethodManager.class).hideSoftInputFromWindow(root.getWindowToken(),0);
        if(field!=null)field.setText("");field=null;
        content.removeAllViews();scroll.scrollTo(0,0);
        TextView heading=label(title,25,true);heading.setAccessibilityHeading(true);add(heading,4);
        notice.setText("");
        exit.setVisibility(View.VISIBLE);
        exit.setText(link!=null?"Cerrar conexión":quick!=null && quick.listening()?"Cancelar":"Volver");
    }
    @Override public void onCreate(Bundle saved){
        super.onCreate(saved);DirectFile.coldStart(getCacheDir());StreamDestination.coldStart(this);theme=new KiwyTheme(this);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);root.setBackgroundColor(theme.page);
        root.setOnApplyWindowInsetsListener((v,in)->ViewerPanel.insets(v,in,panel));
        setContentView(root);
        scroll=new ScrollView(this);root.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
        content=new LinearLayout(this);content.setOrientation(LinearLayout.VERTICAL);scroll.addView(content);
        automatic=label("",16,true);automatic.setVisibility(View.GONE);
        automatic.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);root.addView(automatic);
        notice=label("",15,false);notice.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);root.addView(notice);
        exit=button("Volver",false,()->{if(link!=null || quick!=null && quick.listening())end("Conexión cerrada.");else finish();});
        root.addView(exit,new LinearLayout.LayoutParams(-1,-2));
        if(getIntent().getBooleanExtra("quick",false)){
            // Recreating an Activity must never call or start accepting automatically.
            if(saved!=null){finish();return;}
            quick=new QuickLobby(this);startQuick=true;
        }else home();
    }
    private void home(){
        page("Usar QR");
        paragraph("Crea una invitación para compartir tu pantalla o abre la que recibiste. Ambos pueden enviar archivos.");
        action("Crear invitación",true,()->begin(true,null));
        action("Tengo una invitación",false,()->input(false));
        paragraph("Intercambien los dos códigos en privado y comparen la huella. Los códigos incluyen direcciones IP y vencen en 5 minutos.");
        stun=new CheckBox(this);stun.setText("Buscar conexión por Internet");stun.setTextColor(theme.ink);stun.setChecked(true);
        stun.setTextSize(17);stun.setMinHeight(dp(48));add(stun,10);
        paragraph("Cloudflare recibe tu IP para buscar una ruta directa con STUN. Desmarcar esta opción desactiva STUN, aunque aún pueden existir rutas externas.");
        SharedPreferences history=getSharedPreferences("quick",0);
        long previous=history.getLong("manual",0);
        if(previous>0){
            paragraph("Último enlace manual verificado · "+
                java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.SHORT,java.text.DateFormat.SHORT).format(new java.util.Date(previous))+
                ". Para reconectar, genera códigos nuevos.");
            action("Borrar este registro",false,()->{history.edit().remove("manual").apply();home();});
        }
    }
    private void input(boolean answer){
        answerMode=answer;
        page(answer?"Recibir la respuesta":"Leer invitación");
        paragraph(answer?"Escanea el QR de respuesta o pega el código K1A del otro equipo.":"Escanea el QR inicial o pega el código K1O de quien te invitó.");
        action("Escanear QR",true,()->ScanActivity.requestDirect(this));
        TextView label=label(answer?"Código de respuesta":"Código de invitación",16,true);add(label,14);
        field=new EditText(this);field.setId(View.generateViewId());label.setLabelFor(field.getId());
        field.setTextColor(theme.ink);field.setHintTextColor(theme.muted);field.setHint(answer?"K1A.…":"K1O.…");
        field.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS|InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD);
        field.setSaveEnabled(false);field.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        field.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        field.setSingleLine(true);field.setMinHeight(dp(50));field.setFilters(new InputFilter[]{new InputFilter.LengthFilter(DirectCode.MAX+64)});
        add(field,4);
        action("Pegar código",false,()->{
            ClipData data=getSystemService(ClipboardManager.class).getPrimaryClip();
            CharSequence text=data!=null && data.getItemCount()>0?data.getItemAt(0).getText():null;
            if(text==null || !DirectCode.matches(text.toString()))notice.setText("Copia un código de Directo antes de pegar.");
            else field.setText(text);
        });
        action(answer?"Conectar":"Generar respuesta",true,()->submit(field.getText().toString()));
        if(!answer)action("Cambiar opciones",false,this::home);
    }
    private void submit(String text){
        if(field==null || !DirectCode.matches(text) || !text.trim().startsWith(answerMode?"K1A.":"K1O.")){
            notice.setText(answerMode?"Se requiere la respuesta K1A.":"Usa una invitación K1O.");return;
        }
        if(answerMode){
            page("Conectando equipos…");link.accept(text);
        }else begin(false,text);
    }
    void begin(boolean host,String code){
        if(link!=null || ShareSession.current!=null){notice.setText("Cierra la asistencia activa antes de iniciar otra.");return;}
        link=new DirectLink(host,quick!=null || stun.isChecked(),this);
        page(quick!=null?"Conectando equipos…":host?"Preparando invitación…":"Preparando respuesta…");
        paragraph("Buscando rutas directas. Esto puede tardar unos segundos.");
        link.start(this,code);
    }
    @Override public void present(String code,boolean invitation){
        if(quick!=null){quick.signal(code,invitation);return;}
        page(invitation?"Envía la invitación":"Devuelve la respuesta");
        paragraph(invitation?"En el otro equipo elige Tengo una invitación. Pídele el QR o código de respuesta.":"Entrega este QR o código a quien te invitó. Deja esta pantalla abierta hasta conectar.");
        if(link.noPublicCandidate())
            paragraph("STUN no devolvió una dirección pública. Puedes intentar la conexión, pero otra red podría bloquearla.");
        if(code.length()<=2953)try{
            int width=Math.min(getResources().getDisplayMetrics().widthPixels-dp(48),dp(320));
            com.google.zxing.common.BitMatrix qr=new QRCodeWriter().encode(code,BarcodeFormat.QR_CODE,width,width,
                Collections.singletonMap(EncodeHintType.ERROR_CORRECTION,ErrorCorrectionLevel.L));
            int n=qr.getWidth();int[] pixels=new int[n*n];
            for(int y=0;y<n;y++)for(int x=0;x<n;x++)pixels[y*n+x]=qr.get(x,y)?Color.BLACK:Color.WHITE;
            ImageView image=new ImageView(this);image.setContentDescription(invitation?"Invitación QR de un solo uso":"Respuesta QR de un solo uso");
            image.setImageBitmap(Bitmap.createBitmap(pixels,n,n,Bitmap.Config.ARGB_8888));
            LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,width);p.topMargin=dp(12);content.addView(image,p);
        }catch(Exception ignored){paragraph("El QR no está disponible. Copia el código largo.");}
        else paragraph("El código es demasiado largo para QR. Puedes copiarlo completo.");
        action("Copiar código",!invitation,()->{
            ClipData clip=ClipData.newPlainText("Kiwy Directo",code);
            PersistableBundle privacy=new PersistableBundle();privacy.putBoolean("android.content.extra.IS_SENSITIVE",true);
            clip.getDescription().setExtras(privacy);
            getSystemService(ClipboardManager.class).setPrimaryClip(clip);
            notice.setText("Código copiado. Bórralo del portapapeles después de usarlo.");
        });
        if(invitation)action("Recibir respuesta",true,()->input(true));
        else notice.setText("Esperando la conexión del otro equipo…");
    }
    @Override public void compare(String value){
        if(quick!=null){quick.open();return;}
        page("Compara los 20 caracteres");
        paragraph("Comprueba los cinco grupos por voz o en persona. Si algún carácter cambia, cierra la conexión.");
        TextView text=label(value,24,true);text.setTextColor(theme.accent);text.setTypeface(Typeface.MONOSPACE,Typeface.BOLD);
        text.setContentDescription(value.replace("", " ").trim());add(text,18);
        action("Coinciden los cinco grupos",true,()->{
            page("Esperando confirmación");
            paragraph("La otra persona también debe confirmar los cinco grupos.");
            link.confirm();
        });
        action("No coinciden · Cancelar",false,()->end("Verificación cancelada."));
    }
    @Override public void verified(){
        if(quick!=null){if(!quick.verified())return;}
        else getSharedPreferences("quick",0).edit().putLong("manual",System.currentTimeMillis()).apply();
        ready(quick==null?"Identidad confirmada por ambos equipos.":"Llamada aceptada. Conexión cifrada.");
    }
    void profileUpdated(){
        if(viewer==null){ready("Equipo guardado.");return;}
        panel.saved();progress("Equipo guardado.");
    }
    private void saveThumbnail(){
        PairingViewer source=viewer;
        if(quick==null || source==null || !available())return;
        if(!quick.saved()){quick.save();return;}
        if(!source.thumbnail(bitmap->{
            if(active && viewer==source && quick.saved() && available())quick.thumbnail(bitmap);
        }))progress("Espera a recibir la imagen.");
        else progress("Esperando el siguiente cuadro…");
    }
    void autoIndicator(String text){
        automatic.setText(text);automatic.setVisibility(text==null?View.GONE:View.VISIBLE);
    }
    void ready(String message){
        if(!available())return;
        if(panel!=null){showVideo(true);progress(message);return;}
        page("Conexión verificada");
        paragraph("Cada persona elige qué acepta y dónde lo guarda. "+(link.streaming()?"Hasta 300 GB por archivo.":"Este equipo admite hasta 25 MiB por archivo."));
        if(quick!=null && !quick.temporary)action(quick.saved()?"Editar alias":"Guardar equipo",false,quick::save);
        if(quick!=null)quick.sessionOption();
        action(canSendBatch()?"Enviar archivos":"Enviar archivo",true,this::choose);
        if(link.host){
            action("Compartir este Android",false,this::share);
            paragraph("Android pedirá permiso antes de mostrar tu pantalla. Durante la asistencia se pausan las transferencias.");
        }else paragraph("El otro equipo puede ofrecerte ver su pantalla. Tú eliges si quieres conectarte.");
        if(!getSystemService(NotificationManager.class).areNotificationsEnabled())
            action("Activar avisos de transferencia",false,this::notificationHelp);
        notice.setText(message);
    }
    private void notificationHelp(){
        new AlertDialog.Builder(this).setTitle("Avisos de transferencia")
            .setMessage("Puedes ver el progreso y tocar Detener mientras eliges o transfieres un archivo. En el siguiente aviso permite las notificaciones. También puedes activarlas en Ajustes → Apps → Kiwy Remote → Notificaciones.")
            .setNegativeButton("Ahora no",null).setPositiveButton("Continuar",(d,i)->{
                if(!available() || busy())return;
                if(Build.VERSION.SDK_INT>=33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)!=android.content.pm.PackageManager.PERMISSION_GRANTED)
                    requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS},43);
                else try{
                    startActivity(new Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE,getPackageName()));
                }catch(ActivityNotFoundException missing){progress("Activa las notificaciones de Kiwy desde Ajustes.");}
            }).show();
    }
    @Override public void onRequestPermissionsResult(int request,String[] permissions,int[] results){
        super.onRequestPermissionsResult(request,permissions,results);
        if(request==43 && available() && !busy())ready(getSystemService(NotificationManager.class).areNotificationsEnabled()?
            "Notificaciones activadas.":"Puedes cancelar desde Kiwy o activar los avisos en Ajustes.");
    }
    private boolean available(){return !finishing && link!=null && link.ready();}
    private boolean busy(){return selecting || transfer!=null || sharing!=null || viewer!=null || mediaRequested || ShareSession.current!=null;}
    private void choose(){
        if(!available() || busy())return;
        pickFiles();
    }
    private boolean canSendBatch(){
        return available() && link.macBatch() && (quick==null || quick.macDestination()!=null);
    }
    private void pickFiles(){
        Intent picker=new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");
        if(canSendBatch())picker.putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true);
        preparePicker(picker,OPEN);
    }
    private void preparePicker(Intent intent,int request){
        pendingPicker=intent;pickerRequest=request;selecting=true;
        if(!FileTransferService.begin(this))stopFile("Abre Kiwy y vuelve a intentar la transferencia.");
    }
    void openDocumentPicker(){
        if(!available() || !active || !selecting || pendingPicker==null || ShareSession.current!=null){
            stopFile("Selección cancelada.");return;
        }
        Intent picker=pendingPicker;pendingPicker=null;pickerOpen=true;
        try{startActivityForResult(picker,pickerRequest);}
        catch(RuntimeException unavailable){pickerOpen=false;stopFile("Se necesita un selector de archivos de Android.");}
    }
    private void releaseFile(){
        if(pinDialog!=null){pinDialog.dismiss();pinDialog=null;}
        int request=pickerRequest;
        boolean dismiss=pickerOpen;
        pickerOpen=selecting=false;selected=null;pickerRequest=0;pendingPicker=null;
        root.setKeepScreenOn(false);
        FileTransferService.release(this);
        if(dismiss)try{finishActivity(request);}catch(RuntimeException ignored){}
    }
    void stopFile(String reason){
        if(transfer!=null)transfer.cancel(reason);
        else{releaseFile();if(available())ready(reason);}
    }
    private void transferPage(String title){
        root.setKeepScreenOn(true);
        FileTransferService.update(this,transfer==null,-1);
        page(title);action("Cancelar transferencia",false,()->stopFile("Transferencia cancelada."));
    }
    @Override public void offered(DirectFile item){
        page("Archivo entrante");
        paragraph("El otro equipo quiere enviarte");
        add(label(item.name,19,true),10);
        paragraph(android.text.format.Formatter.formatFileSize(this,item.size)+" · "+(item.streaming?
            "Se escribirá en el destino elegido y se comprobará al terminar. No lo abras durante la transferencia.":
            "Se comprobará la integridad antes de guardar.")+" Acepta solo archivos que esperes.");
        action("Rechazar archivo",false,()->{if(transfer!=null)transfer.cancel("Archivo rechazado.");});
        action("Aceptar y elegir destino",true,()->{
            if(!available() || transfer==null || selecting || ShareSession.current!=null)return;
            selected=transfer;
            preparePicker(new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .setType("application/octet-stream").putExtra(Intent.EXTRA_TITLE,item.name),SAVE);
        });
    }
    @Override public void progress(String message){
        notice.setText(message);
        if(panel!=null && panel.getVisibility()==View.VISIBLE)panel.status(message);
    }
    @Override public void requestPin(DirectTransfer request,String id,String description){
        String destination=quick==null?"Mac vinculada por QR":quick.macDestination();
        if(request!=transfer || !active || !available() || !link.macFileGate() || destination==null
                || pinDialog!=null || isFinishing() || isDestroyed() || (viewer!=null && !fileMode())){
            request.cancel("No se pudo confirmar el destino del archivo.");return;
        }
        EditText pin=new EditText(this);
        pin.setSingleLine(true);
        pin.setInputType(InputType.TYPE_CLASS_NUMBER|InputType.TYPE_NUMBER_VARIATION_PASSWORD);
        pin.setFilters(new InputFilter[]{new InputFilter.LengthFilter(12)});
        pin.setHint("NIP de Kiwy · 6 a 12 dígitos");
        pin.setSaveEnabled(false);pin.setFreezesText(false);
        pin.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        if(Build.VERSION.SDK_INT>=29)pin.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS);
        pin.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING |
            android.view.inputmethod.EditorInfo.IME_ACTION_DONE);
        pin.setFilterTouchesWhenObscured(true);
        AlertDialog dialog=new AlertDialog.Builder(this)
            .setTitle("NIP de Kiwy de la Mac")
            .setMessage("Destino · "+destination+"\nEnvío · "+description+
                "\n\nEl NIP se enviará a esa Mac por la conexión cifrada. No escribas tu contraseña de macOS.")
            .setView(pin).setPositiveButton("Confirmar",null)
            .setNegativeButton("Cancelar",(d,i)->request.cancel("Envío cancelado."))
            .setOnCancelListener(d->request.cancel("Envío cancelado.")).create();
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        dialog.setOnDismissListener(d->{pin.getText().clear();if(pinDialog==dialog)pinDialog=null;});
        pinDialog=dialog;dialog.show();
        Button confirm=dialog.getButton(DialogInterface.BUTTON_POSITIVE);
        confirm.setFilterTouchesWhenObscured(true);
        confirm.setOnClickListener(v->{
            if(pinDialog!=dialog || request!=transfer || !active || !available() || !link.macFileGate())return;
            if(!PairingPolicy.FileGate.validPin(pin.getText())){pin.setError("Escribe de 6 a 12 dígitos.");return;}
            request.replyPin(id,pin.getText());
            pin.getText().clear();dialog.dismiss();
        });
        pin.setOnEditorActionListener((v,action,event)->{
            if(action!=android.view.inputmethod.EditorInfo.IME_ACTION_DONE)return false;
            confirm.performClick();return true;
        });
    }
    @Override public void fileProgress(boolean sending,int percent){
        FileTransferService.update(this,sending,percent);
    }
    @Override public void finished(String message){
        releaseFile();transfer=null;
        if(!finishing)ready(message);
    }
    @Override protected void onActivityResult(int request,int result,Intent data){
        super.onActivityResult(request,result,data);
        if(request==SCAN){
            if(result==RESULT_OK && data!=null && field!=null)submit(data.getStringExtra("host"));
            return;
        }
        if((request!=OPEN && request!=SAVE) || !selecting || !pickerOpen || pickerRequest!=request)return;
        pickerOpen=selecting=false;pickerRequest=0;
        DirectTransfer target=selected;selected=null;
        if(!available() || (viewer!=null && (request!=OPEN || !fileMode())) || sharing!=null || ShareSession.current!=null){
            stopFile("La selección se canceló.");return;
        }
        if(result==RESULT_OK && data!=null && request==OPEN && transfer==null){
            ClipData clip=data.getClipData();
            int count=clip==null?1:clip.getItemCount();
            if(count<1 || count>DirectBatch.MAX || (count>1 && !canSendBatch())){
                stopFile(canSendBatch()?"Elige hasta "+DirectBatch.MAX+" archivos.":"Elige un solo archivo.");return;
            }
            ArrayList<Uri> files=new ArrayList<>();
            for(int i=0;i<count;i++){
                Uri uri=clip==null?data.getData():clip.getItemAt(i).getUri();
                if(uri==null || !"content".equals(uri.getScheme()) || files.contains(uri)){
                    stopFile("Selección de archivos no válida.");return;
                }
                files.add(uri);
            }
            transferPage("Preparando envío");
            transfer=new DirectTransfer(this,link,this,true);transfer.send(files);return;
        }
        Uri uri=result==RESULT_OK && data!=null?data.getData():null;
        if(uri==null || !"content".equals(uri.getScheme())){
            stopFile(request==SAVE?"Recepción cancelada.":"Selección cancelada.");return;
        }
        if(request==SAVE && target!=null && target==transfer){
            transferPage("Recibiendo archivo");target.save(uri);
        }else stopFile("La solicitud ya no está activa.");
    }
    @Override public void incoming(JSONObject msg){
        if(!available())return;
        String type=msg.optString("t");
        if(type.equals("videoConfig")){
            Object serial=msg.opt("n");
            if(!link.host || !link.videoSettings() || !(serial instanceof Integer) || (Integer)serial<=0)return;
            VideoProfile value=VideoProfile.parse(msg.optString("profile"));
            boolean applied=sharing!=null && value!=null && value.rate<=(link.extendedFPS()?displayLimit():60)
                && sharing.directVideo(value);
            if(applied)profile=value;
            link.send(json("t","videoResult","n",serial,"applied",applied,"profile",profile.wire()));
            return;
        }
        if(type.equals("videoLimits")){
            if(!link.host && link.extendedFPS() && mediaRequested){
                int limit=VideoProfile.peerLimit(msg.opt("maxFPS"),true);
                if(limit!=hostLimit){
                    hostLimit=limit;
                    if(displays!=null)adaptVideo();
                }
            }
            return;
        }
        if(type.equals("videoResult")){
            if(!link.host && link.videoSettings() && Integer.valueOf(videoSerial).equals(msg.opt("n")))
                finishVideo(Boolean.TRUE.equals(msg.opt("applied")),VideoProfile.parse(msg.optString("profile")));
            return;
        }
        if(type.equals("offer")){
            if(link.host || busy() || !(msg.opt("control") instanceof Boolean) || !DirectCode.video(msg.optString("sdp"))){
                end("No se puede aceptar esta pantalla. Termina la transferencia antes de compartir.");return;
            }
            hostLimit=VideoProfile.peerLimit(msg.opt("maxFPS"),link.extendedFPS());
            mediaRequested=true;peerPlatform=msg.optString("platform");
            if(PairingPolicy.autoView(active && quick!=null && quick.macDestination()!=null,link.host,
                    peerPlatform,msg.opt("control"),msg.opt("autoView"))){
                quick.rememberDestination();
                view(msg.optString("sdp"),true);return;
            }
            page("Invitación a ver pantalla");
            boolean control=msg.optBoolean("control");
            paragraph(control?"Ofrecen permiso de control para esta sesión. Puedes elegir solo ver.":"Te ofrecen una vista de la pantalla sin control.");
            if(!peerPlatform.matches("macos|windows|android"))paragraph("El otro equipo no indicó qué sistema usa. Algunos atajos pueden variar.");
            action("Solo ver",true,()->view(msg.optString("sdp"),false));
            if(control)action("Ver y controlar",false,()->view(msg.optString("sdp"),true));
            action("Rechazar y salir",false,()->end("Pantalla rechazada."));return;
        }
        if(type.equals("answer")){
            if(link.host && sharing!=null && DirectCode.video(msg.optString("sdp")))sharing.directAnswer(msg.optString("sdp"));
            else end("Respuesta de video inesperada.");return;
        }
        if(type.equals("file")){
            String id=msg.optString("id");
            if(!id.matches("[0-9a-f]{32}")){end("Identificador no válido.");return;}
            if(busy() || !active){link.send(json("t","cancel","id",id));return;}
            try{
                Object length=msg.opt("size");
                if(!(length instanceof Integer || length instanceof Long) || !(msg.opt("name") instanceof String) ||
                    (link.streaming()?!Integer.valueOf(2).equals(msg.opt("v")):msg.has("v") && !Integer.valueOf(1).equals(msg.opt("v"))))throw new IllegalArgumentException();
                DirectFile item=link.streaming()?DirectFile.stream(id,msg.optString("name"),msg.optLong("size")):
                    new DirectFile(id,msg.optString("name"),msg.optLong("size"),msg.optString("sha"));
                transfer=new DirectTransfer(this,link,this,false);transfer.receive(item);
            }catch(IllegalArgumentException e){link.send(json("t","cancel","id",id));notice.setText("Se rechazó un archivo no válido o demasiado grande.");}
        }else if(transfer!=null)transfer.message(msg);
    }
    private void share(){
        if(!available() || busy())return;
        sharing=new ShareSession(null);
        sharing.startDirect("Equipo verificado",link.ice(),true,sdp->{
            if(!available()){end("No se pudo compartir la pantalla.");return;}
            watchDisplay();hostLimit=displayLimit();
            if(!link.send(json("t","offer","platform","android","sdp",sdp,"control",sharing.control,
                               "maxFPS",link.extendedFPS()?hostLimit:null)))end("No se pudo compartir la pantalla.");
        },reason->{sharing=null;if(!finishing)end(reason);});
        page("Asistencia en curso");paragraph("El envío de archivos está bloqueado mientras compartes pantalla.");
        startActivity(new Intent(this,ShareActivity.class).putExtra("direct",true));
    }
    private void view(String sdp,boolean control){
        if(!available() || viewer!=null || ShareSession.current!=null)return;
        viewer=new PairingViewer(this,this::progress,()->end(notice.getText().toString()),
            enabled->{if(panel!=null)panel.controls(enabled);},control,"android".equals(peerPlatform));
        panel=new ViewerPanel(this,viewer,peerPlatform,()->end("Conexión cerrada."),
            quick!=null && !quick.temporary?this::saveThumbnail:null,quick!=null && quick.saved(),this::sendFromViewer);
        root.addView(panel,new LinearLayout.LayoutParams(-1,0,1));showVideo(true);
        viewer.receiveDirect(sdp,link.ice(),answer->{
            if(!available() || !link.send(json("t","answer","sdp",answer))){
                end("No se pudo responder a la invitación.");return;
            }
            if(!link.videoSettings())return;
            watchDisplay();viewerLimit=displayLimit();
            panel.enableVideo(this::requestVideo);
            VideoProfile saved=quick==null?null:quick.videoProfile();
            preferredVideo=saved==null?VideoProfile.AUTO:saved;
            adaptVideo();
        });
    }
    private void showVideo(boolean show){
        panel.setVisibility(show?View.VISIBLE:View.GONE);
        int other=show?View.GONE:View.VISIBLE;
        scroll.setVisibility(other);notice.setVisibility(other);exit.setVisibility(other);
        ViewerPanel.immersive(root,show);
    }
    // File selection releases pressed keys, not the host's grant. A withdrawal
    // received while the picker is open is handled by the original viewer.
    private boolean canSendFromViewer(){
        return viewer!=null && "macos".equals(peerPlatform) && (link.macFileGate() || !viewer.controlRequested());
    }
    private boolean fileMode(){
        return panel!=null && panel.getVisibility()==View.GONE && canSendFromViewer();
    }
    private void sendFromViewer(){
        if(viewer==null || !available() || !active || transfer!=null || selecting || ShareSession.current!=null)return;
        if(!"macos".equals(peerPlatform)){
            new AlertDialog.Builder(this).setTitle("Enviar archivo")
                .setMessage("Este equipo pausa los archivos al compartir pantalla. Para enviar uno, cierra la conexión, vuelve a conectar y elige Enviar archivo antes de compartir pantalla.")
                .setPositiveButton("Entendido",null).show();
            return;
        }
        if(!canSendFromViewer()){
            new AlertDialog.Builder(this).setTitle("Actualiza Kiwy en la Mac")
                .setMessage("Para enviar archivos sin perder el control, actualiza Kiwy en la Mac y vuelve a conectar.")
                .setPositiveButton("Entendido",null).show();
            return;
        }
        viewer.release();
        showVideo(false);page(canSendBatch()?"Enviar archivos":"Enviar archivo");
        pickFiles();
    }
    @Override public void onBackPressed(){
        if(panel!=null && panel.expanded())panel.collapse();
        else if(transfer!=null || selecting)stopFile("Transferencia cancelada.");
        else if(viewer!=null || quick!=null)end("Conexión cerrada.");
        else super.onBackPressed();
    }
    @Override public void failure(String reason){end(reason);}
    void end(String reason){
        if(finishing)return;finishing=true;
        if(displays!=null){displays.unregisterDisplayListener(displayListener);displays=null;}
        root.removeCallbacks(refreshLimit);
        hostLimit=viewerLimit=60;
        preferredVideo=VideoProfile.AUTO;pendingPreference=null;
        limitsChangedDuringRequest=waitingForVideo=false;
        if(transfer!=null)transfer.cancel("Conexión cerrada.");
        releaseFile();
        if(sharing!=null)sharing.stop(reason);
        if(viewer!=null){
            panel.removeCallbacks(videoTimeout);pendingVideo=null;
            viewer.close();root.removeView(panel);viewer=null;panel=null;
            ViewerPanel.immersive(root,false);
        }
        if(quick!=null)quick.close();
        if(link!=null)link.close();link=null;
        scroll.setVisibility(View.VISIBLE);exit.setVisibility(View.VISIBLE);notice.setVisibility(View.VISIBLE);
        profile=VideoProfile.AUTO;
        mediaRequested=selecting=false;selected=null;peerPlatform=null;
        if(!isFinishing() && !isDestroyed()){
            if(quick!=null){
                setResult(RESULT_OK,new Intent().putExtra("message",reason));finish();
            }else{home();notice.setText(reason);}
        }
        finishing=false;
    }
    @Override protected void onResume(){
        super.onResume();active=true;userLeaving=false;
        if(startQuick){
            startWhenReady();
        }else if(quick!=null)quick.resume();
        if(link!=null)link.checkExpiry();
    }
    private void startWhenReady(){
        if(!startQuick || !active || isFinishing())return;
        if(getIntent().hasExtra("request")){
            if(!hasWindowFocus())return;
            if(QuickLobby.locked(this)){root.postDelayed(this::startWhenReady,250);return;}
        }
        startQuick=false;
        quick.start(getIntent().getStringExtra("origin"),getIntent().getStringExtra("dial"));
    }
    @Override protected void onPause(){
        active=false;
        if(pinDialog!=null && transfer!=null)transfer.cancel("Envío cancelado al salir de Kiwy.");
        if(quick!=null)quick.pause();
        super.onPause();
    }
    @Override public void onWindowFocusChanged(boolean focus){
        super.onWindowFocusChanged(focus);
        if(focus && startQuick)startWhenReady();
        else if(focus && quick!=null)quick.focused();
        if(!focus && viewer!=null)viewer.release();
    }
    @Override protected void onUserLeaveHint(){
        userLeaving=true;
        super.onUserLeaveHint();
    }
    @Override protected void onStop(){
        if(quick!=null && quick.listening() && (userLeaving || !quick.keepOnLock()))
            end("Se detuvo la recepción de llamadas al salir de esta pantalla.");
        if(viewer!=null && !(pickerOpen && pickerRequest==OPEN && fileMode()))
            end("Se cerró la asistencia al salir del visor.");
        super.onStop();
    }
    @Override protected void onDestroy(){end("Sesión finalizada.");super.onDestroy();}
}
