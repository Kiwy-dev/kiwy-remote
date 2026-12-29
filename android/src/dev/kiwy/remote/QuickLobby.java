package dev.kiwy.remote;

import android.app.AlertDialog;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.view.View;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.TextView;
import org.json.JSONObject;
import static dev.kiwy.remote.PairAPI.json;

/** Only an accepted, matching request id can initiate a Direct offer or answer. */
final class QuickLobby {
    static final String DEFAULT_ORIGIN="https://kiwy-remote-quick.kiwystudio.workers.dev";
    private enum State {OFF,CONNECTING,IDLE,DIALING,RING,CALLING,ACCEPTING,WAIT_OFFER,NEGOTIATING,OPEN}
    private final DirectActivity app;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final Runnable timedOut=()->abort("Se agotó el tiempo de conexión. Inténtalo de nuevo.");
    private State state=State.OFF;
    private String origin,name,number,rid,target;
    private QuickProfile peer;
    private QuickStore store;
    private QuickSocket socket;
    private boolean automaticHost,offered,applied,autoAccepted;
    private String localTag;
    QuickLobby(DirectActivity context){
        app=context;
        android.content.SharedPreferences prefs=app.getSharedPreferences("quick",0);
        origin=prefs.getString("origin",DEFAULT_ORIGIN);name=prefs.getString("name","Android");
    }
    void ui(Runnable work){main.post(work);}
    private void waitFor(long ms){main.removeCallbacks(timedOut);main.postDelayed(timedOut,ms);}
    private EditText input(String title,String value,String hint,int type){
        TextView label=app.label(title,16,true);app.add(label,12);
        EditText view=new EditText(app);view.setSingleLine(true);view.setInputType(type);
        view.setId(View.generateViewId());label.setLabelFor(view.getId());view.setMinHeight(app.dp(48));
        view.setTextColor(app.theme.ink);view.setHintTextColor(app.theme.muted);view.setHint(hint);view.setText(value);
        view.setSaveEnabled(false);view.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);app.add(view,1);
        return view;
    }
    void home(){
        app.page("Por código");
        app.paragraph("Conéctate con un número de 12 dígitos. Recibirás llamadas solo mientras tengas abierta esta pantalla.");
        if(origin.isEmpty())app.paragraph("No hay servidor predeterminado. Configura la misma dirección HTTPS de confianza en ambos equipos.");
        EditText url=input("Servidor HTTPS",origin,"https://…",InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);
        EditText alias=input("Nombre de este dispositivo",name,"Nombre para las llamadas",InputType.TYPE_CLASS_TEXT);
        app.action("Conectarme",true,()->{
            try{
                String host=QuickProfile.origin(url.getText().toString());
                String local=QuickProfile.clean(alias.getText().toString());
                if(host.equals(origin) && host.equals(app.getSharedPreferences("quick",0).getString("origin",""))){
                    configure(host,local);return;
                }
                new AlertDialog.Builder(app).setTitle("¿Confías en este servidor?").setMessage(host+
                    "\n\nEl servidor asigna los números y confirma quién llama. Recibe tu nombre, una credencial exclusiva de este servidor y datos de conexión. Cloudflare STUN conocerá tu IP pública cuando acepten la llamada.")
                    .setPositiveButton("Confiar y conectar",(d,i)->configure(host,local)).setNegativeButton("Cancelar",null).show();
            }catch(IllegalArgumentException e){app.progress("Indica un origen HTTPS sin rutas y un nombre de 1 a 48 caracteres.");}
        });
        app.paragraph("El número se conserva en esta instalación para este servidor. La llamada usa Cloudflare STUN para encontrar una ruta y comparte tu IP con ese servicio. Si no tienes servidor usa Directo por QR.");
        if(!origin.isEmpty()){
            store=new QuickStore(app,origin);history();
        }
    }
    private void configure(String host,String local){
        origin=host;name=local;store=new QuickStore(app,origin);
        store.prefs.edit().putString("origin",origin).putString("name",name).apply();listen(null);
    }
    private void listen(String dial){
        if(!app.active || socket!=null || ShareSession.current!=null){app.progress("Cierra la asistencia activa antes de continuar.");return;}
        target=dial;state=State.CONNECTING;
        app.page("Conectando…");app.paragraph(origin);
        waitFor(16000);
        try{socket=new QuickSocket(this,store,origin,name);socket.connect();}
        catch(Exception|LinkageError error){abort("No se pudo abrir la conexión segura.");}
    }
    private void lobby(){
        state=State.IDLE;main.removeCallbacks(timedOut);
        app.page("Tu número");
        TextView id=app.label(QuickProfile.group(number),27,true);id.setTextColor(app.theme.accent);
        id.setTextIsSelectable(true);id.setContentDescription(QuickProfile.group(number).replace(""," ").trim());app.add(id,6);
        app.paragraph("Disponible en "+origin+" mientras tengas abierta esta pantalla.");
        int allowed=0;
        for(QuickProfile p:store.list())if(store.enabled(p))allowed++;
        if(allowed>0)app.add(app.label("Aceptación automática activa · "+allowed+(allowed==1?" equipo":" equipos"),16,true),8);
        EditText other=input("Número del otro equipo","","12 dígitos",InputType.TYPE_CLASS_NUMBER);
        app.action("Llamar",true,()->dial(other.getText().toString().replace(" ","")));
        app.action("Dejar de recibir llamadas",false,()->abort("Ya no estás disponible."));
        history();
    }
    private void history(){
        java.util.List<QuickProfile> contacts=store.list();
        if(contacts.isEmpty())return;
        app.add(app.label("Guardados y recientes",19,true),16);
        app.paragraph("Registro local de "+origin+". Cada equipo decide si acepta tus llamadas automáticamente.");
        for(QuickProfile p:contacts){
            if(p.saved && store.image(p).isFile()){
                Bitmap photo=BitmapFactory.decodeFile(store.image(p).getPath());
                if(photo!=null){
                    ImageView view=new ImageView(app);view.setImageBitmap(photo);view.setContentDescription("Miniatura guardada de "+p.title());
                    view.setAdjustViewBounds(true);view.setMaxHeight(app.dp(120));app.add(view,12);
                }
            }
            app.add(app.label((p.saved?"Guardado · ":"Reciente · ")+p.title(),17,true),12);
            app.paragraph(QuickProfile.group(p.id)+" · "+p.platform+"\n"+
                java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.SHORT,java.text.DateFormat.SHORT).format(new java.util.Date(p.time)));
            app.action("Llamar a "+p.title(),false,()->{if(state==State.OFF)listen(p.id);else dial(p.id);});
            app.action(p.saved?"Editar u olvidar":"Guardar u olvidar",false,()->edit(p));
            if(p.saved)trustOption(p);
        }
        app.action("Borrar historial y guardados",false,()->{
            new AlertDialog.Builder(app).setTitle("¿Olvidar todos los equipos de este servidor?")
                .setMessage("También se eliminan los alias, las identidades de confianza y las miniaturas de esta lista.")
                .setNegativeButton("Cancelar",null).setPositiveButton("Borrar",(d,i)->{store.clear();refresh();}).show();
        });
    }
    void sessionOption(){if(saved())trustOption(peer);}
    private void trustOption(QuickProfile p){
        android.widget.CheckBox choice=new android.widget.CheckBox(app);
        choice.setText("Aceptar conexiones automáticamente");
        choice.setContentDescription("Aceptar conexiones automáticamente de "+p.title()+" · "+QuickProfile.group(p.id));
        choice.setTextSize(16);choice.setTextColor(app.theme.ink);choice.setMinHeight(app.dp(50));
        choice.setChecked(store.enabled(p));choice.setSaveEnabled(false);app.add(choice,4);
        choice.setOnClickListener(v->{
            if(!choice.isChecked()){
                store.revoke(p);
                if(state==State.IDLE)lobby();
                app.progress("Desactivado. La próxima llamada requerirá tu confirmación.");
                return;
            }
            choice.setChecked(false);
            String own=store.localFor(p),binding=store.proofFor(p);
            if(own==null || (number!=null && !number.equals(own))){
                app.progress("Confirma una llamada con este equipo antes de activar la aceptación automática.");return;
            }
            QuickStore authorized=store;State before=state;
            new AlertDialog.Builder(app).setTitle("¿Aceptar llamadas sin confirmar?")
                .setMessage("Solo de "+p.title()+" · "+QuickProfile.group(p.id)+" en "+origin+
                    ".\n\nEste Android ("+QuickProfile.group(own)+") aceptará las próximas llamadas mientras esté desbloqueado y tengas Tu número en primer plano. La pantalla, el control y cada archivo seguirán pidiendo permiso. Puedes desmarcar esta opción en cualquier momento.")
                .setNegativeButton("Cancelar",null)
                .setPositiveButton("Activar",(d,i)->{
                    if(!app.active || store!=authorized || state!=before || !choice.isAttachedToWindow())return;
                    if(!store.allow(p,binding)){app.progress("No se pudo autorizar. Comprueba de nuevo la identidad.");return;}
                    choice.setChecked(true);
                    if(state==State.IDLE)lobby();
                    app.progress("Aceptación automática activada para "+p.title()+".");
                }).show();
        });
    }
    private boolean visible(){
        return app.active && app.hasWindowFocus() && !app.isFinishing() &&
            !app.getSystemService(android.app.KeyguardManager.class).isDeviceLocked() &&
            app.getSystemService(android.os.PowerManager.class).isInteractive();
    }
    private void rejectIdentity(){
        store.invalidate(peer);
        String request=rid;rid=null;
        if(automaticHost)send(json("t","reject","rid",request));
        else send(json("t","cancel","rid",request));
        abort("Cambió la identidad. Se rechazó la llamada y se desactivó la aceptación automática.");
    }
    private void refresh(){if(state==State.OFF)home();else if(state==State.IDLE)lobby();else if(state==State.OPEN)app.profileUpdated();}
    void edit(QuickProfile p){
        EditText alias=new EditText(app);alias.setSingleLine(true);alias.setHint("Alias local");alias.setText(p.alias);
        alias.setContentDescription("Alias local");alias.setSaveEnabled(false);alias.setMinHeight(app.dp(48));
        AlertDialog.Builder d=new AlertDialog.Builder(app).setTitle("Guardar equipo").setMessage(p.name+" · "+QuickProfile.group(p.id))
            .setView(alias).setNegativeButton("Cancelar",null).setPositiveButton("Guardar",(dialog,i)->{
                try{
                    String value=alias.getText().toString().trim();
                    p.alias=value.isEmpty()?"":QuickProfile.clean(value);p.saved=true;store.remember(p);refresh();
                }catch(IllegalArgumentException invalid){app.progress("El alias admite hasta 48 caracteres.");}
            });
        if(state!=State.OPEN)d.setNeutralButton("Olvidar",(dialog,i)->{
            new AlertDialog.Builder(app).setTitle("¿Olvidar este equipo?")
                .setMessage("Se quitarán la identidad de confianza y su miniatura. No se elimina tu número.")
                .setNegativeButton("Cancelar",null).setPositiveButton("Olvidar",(box,a)->{store.forget(p);refresh();}).show();
        });
        d.show();
    }
    private void dial(String id){
        if(state!=State.IDLE)return;
        if(!id.matches("[0-9]{12}") || id.equals(number)){app.progress("Escribe los 12 dígitos de otro equipo.");return;}
        target=id;state=State.DIALING;app.page("Llamando…");app.paragraph(QuickProfile.group(id));waitFor(60000);
        send(json("t","call","id",id));
    }
    private void send(JSONObject packet){
        try{
            if(socket==null || !socket.isOpen())throw new IllegalStateException();
            socket.send(packet.toString());
        }catch(RuntimeException closed){abort("Se perdió la conexión con el servidor.");}
    }
    private boolean answerExchanged(){return state==State.NEGOTIATING && (automaticHost?applied:offered);}
    void failed(QuickSocket source,String reason){
        if(source!=socket || state==State.OPEN)return;
        if(answerExchanged()){socket=null;return;}
        abort(reason);
    }
    private static String error(String reason){
        switch(reason){
            case "offline":return "Número no disponible. Pide que abran Por código y comprueba el servidor.";
            case "busy":return "El otro equipo está ocupado.";
            case "rejected":return "La otra persona rechazó la llamada.";
            case "duplicate":return "Este número ya está conectado.";
            case "limit":return "Demasiados intentos. Espera un momento y vuelve a conectar.";
            case "cancelled":return "Llamada cancelada.";
            case "timeout":case "expired":return "La llamada venció.";
            default:return "La llamada terminó. Revisa el número y el servidor.";
        }
    }
    void message(QuickSocket source,JSONObject event){
        if(source!=socket || state==State.OPEN || !app.active)return;
        String t=event.optString("t"),request=event.optString("rid");
        try{
            if("error".equals(t)){abort(error(event.optString("reason")));return;}
            if("hello".equals(t) && state==State.CONNECTING){
                String tag=event.getString("tag");number=event.getString("id");
                if(!tag.equals(source.expectedTag) || !number.equals(QuickProfile.number(tag)))throw new IllegalArgumentException();
                localTag=tag;String dial=target;lobby();if(dial!=null)dial(dial);return;
            }
            if(!request.matches("[a-f0-9]{32}"))return;
            if(("ring".equals(t) && state==State.IDLE) || ("calling".equals(t) && state==State.DIALING)){
                JSONObject o=event.getJSONObject("peer");
                peer=new QuickProfile(o.getString("id"),o.getString("tag"),o.getString("name"),o.getString("platform"));
                automaticHost="ring".equals(t);
                if(peer.id.equals(number) || !automaticHost && !peer.id.equals(target))throw new IllegalArgumentException();
                rid=request;
                try{store.check(peer);}catch(IllegalStateException changed){rejectIdentity();return;}
                QuickTrust.Decision choice=store.decision(peer,number,localTag,automaticHost,state==State.IDLE);
                if(choice==QuickTrust.Decision.REJECT){rejectIdentity();return;}
                if(choice==QuickTrust.Decision.ACCEPT && visible()){
                    autoAccepted=true;state=State.ACCEPTING;
                    app.autoIndicator("Llamada automática · "+peer.title()+" · "+QuickProfile.group(peer.id));
                    app.page("Aceptando equipo de confianza");
                    app.paragraph("Puedes cancelar la conexión. Compartir pantalla o archivos sigue requiriendo permiso.");
                    waitFor(60000);send(json("t","accept","rid",rid));return;
                }
                state=automaticHost?State.RING:State.CALLING;
                app.page(automaticHost?"Llamada entrante":"Esperando respuesta");
                app.add(app.label(QuickProfile.group(peer.id),24,true),12);
                app.paragraph("Nombre indicado por el equipo · "+peer.name+" · "+peer.platform);
                if(peer.saved)app.paragraph("Guardado como "+peer.title());
                app.paragraph("Aceptar conecta los equipos. El envío de archivos, la pantalla y el control requieren permisos separados.");
                if(automaticHost){
                    app.action("Aceptar",true,()->{
                        if(state!=State.RING)return;
                        state=State.ACCEPTING;app.page("Aceptando llamada…");
                        send(json("t","accept","rid",rid));
                    });
                    app.action("Rechazar",false,()->{send(json("t","reject","rid",rid));rid=null;abort("Llamada rechazada.");});
                }
                waitFor(60000);return;
            }
            if(!request.equals(rid))return;
            if("end".equals(t)){
                String reason=event.optString("reason");
                // Signaling can finish while DTLS is opening. Explicit cancellation still wins.
                if(!answerExchanged() || !("offline".equals(reason) || "complete".equals(reason)))abort(error(reason));
                return;
            }
            if("accepted".equals(t) && (automaticHost?state==State.ACCEPTING:state==State.CALLING)){
                if(autoAccepted && (!visible() || store.decision(peer,number,localTag,true,true)!=QuickTrust.Decision.ACCEPT)){
                    abort("Se canceló la aceptación automática.");return;
                }
                main.removeCallbacks(timedOut);waitFor(120000);
                if(automaticHost){state=State.NEGOTIATING;app.begin(true,null);}
                else{state=State.WAIT_OFFER;app.page("Conectando con "+peer.title()+"…");}
                return;
            }
            if("offer".equals(t) && !automaticHost && state==State.WAIT_OFFER){
                state=State.NEGOTIATING;app.begin(false,event.getString("code"));return;
            }
            if("answer".equals(t) && automaticHost && state==State.NEGOTIATING && offered && !applied){
                applied=true;app.link.accept(event.getString("code"));return;
            }
        }catch(IllegalStateException changed){abort("Cambió la identidad del número. Confirma con su dueño antes de olvidar el registro.");}
        catch(Exception malformed){abort("La identidad o respuesta del servidor no es válida.");}
    }
    void signal(String code,boolean invitation){
        if(state!=State.NEGOTIATING || offered || invitation!=automaticHost){abort("Solicitud no válida.");return;}
        offered=true;send(json("t",invitation?"offer":"answer","rid",rid,"code",code));
    }
    void open(){
        if(state!=State.NEGOTIATING || !offered || (automaticHost && !applied)){abort("Solicitud no autorizada.");return;}
        state=State.OPEN;main.removeCallbacks(timedOut);
        QuickSocket old=socket;socket=null;
        if(old!=null){
            try{old.send(json("t","done","rid",rid).toString());}catch(RuntimeException ignored){}
            old.retire();
        }
        app.link.confirm();
    }
    void verified(){
        peer.time=System.currentTimeMillis();
        if(autoAccepted)store.remember(peer);
        else store.verified(peer,number,localTag);
    }
    void save(){if(state==State.OPEN && peer!=null)edit(peer);}
    boolean saved(){return state==State.OPEN && peer!=null && peer.saved;}
    void thumbnail(Bitmap bitmap){
        if(!saved())return;
        try{store.thumbnail(peer,bitmap);app.progress("Miniatura guardada solo en este Android.");}
        catch(Exception failure){app.progress("No se pudo guardar la miniatura.");}
    }
    boolean listening(){return state!=State.OFF && state!=State.OPEN;}
    void abort(String reason){app.end(reason);}
    void close(){
        main.removeCallbacksAndMessages(null);
        if(socket!=null){
            QuickSocket old=socket;socket=null;
            if(rid!=null && old.isOpen())try{old.send(json("t","cancel","rid",rid).toString());}catch(RuntimeException ignored){}
            old.retire();
        }
        peer=null;target=rid=number=localTag=null;autoAccepted=false;app.autoIndicator(null);
        offered=applied=automaticHost=false;state=State.OFF;
    }
}
