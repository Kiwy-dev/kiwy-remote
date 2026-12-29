package dev.kiwy.remote;

import android.app.AlertDialog;
import android.graphics.Bitmap;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.widget.EditText;
import org.json.JSONObject;
import static dev.kiwy.remote.PairAPI.json;

/** Only an accepted, matching request id can initiate a Direct offer or answer. */
final class QuickLobby {
    static final String DEFAULT_ORIGIN="https://kiwy-remote-quick.kiwystudio.workers.dev";
    private enum State {OFF,CONNECTING,IDLE,DIALING,RING,CALLING,ACCEPTING,WAIT_OFFER,NEGOTIATING,OPEN}
    private final DirectActivity app;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final Runnable timedOut=()->abort("Se agotó el tiempo de conexión. Inténtalo de nuevo.");
    private final QuickPause paused=new QuickPause();
    private final Runnable pauseExpired=()->abort("Se interrumpió la conexión. Mantén Kiwy en pantalla y vuelve a intentarlo.");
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
    void pause(){
        if(!listening())return;
        paused.begin(SystemClock.elapsedRealtime());
        main.postDelayed(pauseExpired,QuickPause.GRACE_MS);
    }
    private void defer(Runnable work){
        if(!paused.defer(SystemClock.elapsedRealtime(),work))pauseExpired.run();
    }
    void resume(){
        main.removeCallbacks(pauseExpired);
        if(!listening() || !app.active || app.isFinishing()){paused.clear();return;}
        if(!stillAuthorized())return;
        if(!paused.resume(SystemClock.elapsedRealtime()))pauseExpired.run();
    }
    // Launched only from the internal, explicit Activate / Connect actions in MainActivity.
    void start(String requestedOrigin,String dial){
        try{
            if(!QuickProfile.origin(origin).equals(requestedOrigin) ||
               !origin.equals(app.getSharedPreferences("quick",0).getString("approvedOrigin",null)))
                throw new IllegalArgumentException();
            name=QuickProfile.clean(name);store=new QuickStore(app,origin);
            listen(dial==null?null:QuickProfile.destination(dial,store.knownNumber()));
        }catch(IllegalArgumentException e){abort("Revisa los datos de conexión en Ajustes.");}
    }
    private void listen(String dial){
        if(!app.active || socket!=null || ShareSession.current!=null){abort("Cierra la asistencia activa antes de continuar.");return;}
        target=dial;state=State.CONNECTING;
        app.page(dial==null?"Activando tu código…":"Conectando…");
        waitFor(16000);
        try{socket=new QuickSocket(this,store,origin,name);socket.connect();}
        catch(Exception|LinkageError error){abort("No se pudo abrir la conexión segura.");}
    }
    private void lobby(){
        app.page("Recibir conexiones");
        QuickHome cards=new QuickHome(app,number);
        app.add(cards.local(true,()->abort("Código desactivado.")),12);
        int trusted=0;
        for(QuickProfile p:store.list())if(store.enabled(p))trusted++;
        if(trusted>0)app.paragraph("Aceptación automática activa para "+trusted+(trusted==1?" equipo.":" equipos."));
        app.add(cards.remote(this::dial),14);
        QuickDirectory.render(app,app.body(),store,false,this::dial,null,null);
        app.receiving();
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
                    ".\n\nEste Android ("+QuickProfile.group(own)+") aceptará las próximas llamadas mientras esté desbloqueado y tengas el código activo en primer plano. La pantalla, el control y cada archivo seguirán pidiendo permiso. Puedes desmarcar esta opción en cualquier momento.")
                .setNegativeButton("Cancelar",null)
                .setPositiveButton("Activar",(d,i)->{
                    if(!app.active || store!=authorized || state!=before || !choice.isAttachedToWindow())return;
                    if(!store.allow(p,binding)){app.progress("No se pudo autorizar. Comprueba de nuevo la identidad.");return;}
                    choice.setChecked(true);
                    app.progress("Aceptación automática activada para "+p.title()+".");
                }).show();
        });
    }
    private boolean visible(){
        return app.active && app.hasWindowFocus() && !app.isFinishing() &&
            !app.getSystemService(android.app.KeyguardManager.class).isDeviceLocked() &&
            app.getSystemService(android.os.PowerManager.class).isInteractive();
    }
    private boolean stillAuthorized(){
        if(!autoAccepted)return true;
        try{
            if(visible() && store.decision(peer,number,localTag,true,true)==QuickTrust.Decision.ACCEPT)return true;
        }catch(IllegalStateException unreadable){
            abort("No se pudo verificar la identidad guardada.");return false;
        }
        abort("Se canceló la aceptación automática.");return false;
    }
    private void rejectIdentity(){
        store.invalidate(peer);
        String request=rid;rid=null;
        if(automaticHost)send(json("t","reject","rid",request));
        else send(json("t","cancel","rid",request));
        abort("Cambió la identidad. Se rechazó la llamada y se desactivó la aceptación automática.");
    }
    private void edit(QuickProfile p){
        EditText alias=new EditText(app);alias.setSingleLine(true);alias.setHint("Alias local");alias.setText(p.alias);
        alias.setContentDescription("Alias local");alias.setSaveEnabled(false);alias.setMinHeight(app.dp(48));
        AlertDialog.Builder d=new AlertDialog.Builder(app).setTitle("Guardar equipo").setMessage(p.name+" · "+QuickProfile.group(p.id))
            .setView(alias).setNegativeButton("Cancelar",null).setPositiveButton("Guardar",(dialog,i)->{
                try{
                    String value=alias.getText().toString().trim();
                    p.alias=value.isEmpty()?"":QuickProfile.clean(value);p.saved=true;store.remember(p);app.profileUpdated();
                }catch(IllegalArgumentException invalid){app.progress("El alias admite hasta 48 caracteres.");}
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
            case "offline":return "Código inactivo. Pide que lo activen en Inicio y comprueba el servidor.";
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
        if(source!=socket || !listening())return;
        String t=event.optString("t");
        // A cancellation must win over a deferred answer or channel opening.
        if(!app.active && !"error".equals(t) && !("end".equals(t) && event.optString("rid").equals(rid))){
            defer(()->receive(source,event,false));return;
        }
        receive(source,event,app.active);
    }
    private void receive(QuickSocket source,JSONObject event,boolean live){
        if(source!=socket || !listening() || app.isFinishing())return;
        String t=event.optString("t"),request=event.optString("rid");
        try{
            if("error".equals(t)){abort(error(event.optString("reason")));return;}
            if("hello".equals(t) && state==State.CONNECTING){
                String tag=event.getString("tag");number=event.getString("id");
                if(!tag.equals(source.expectedTag) || !number.equals(QuickProfile.number(tag)))throw new IllegalArgumentException();
                localTag=tag;store.receivedNumber(number);
                state=State.IDLE;main.removeCallbacks(timedOut);
                if(number.equals(target)){abort("Es tu propio código. Usa el del otro equipo.");return;}
                if(target!=null)dial(target);else lobby();
                return;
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
                // A call received during a pause always needs explicit confirmation.
                if(live && choice==QuickTrust.Decision.ACCEPT && visible()){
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
                if(!stillAuthorized())return;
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
        if(!app.active){defer(()->signal(code,invitation));return;}
        if(state!=State.NEGOTIATING || offered || invitation!=automaticHost){abort("Solicitud no válida.");return;}
        offered=true;send(json("t",invitation?"offer":"answer","rid",rid,"code",code));
    }
    void open(){
        if(!app.active){defer(this::open);return;}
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
    String macDestination(){
        if(state!=State.OPEN || automaticHost || peer==null || !"macos".equals(peer.platform) || !peer.id.equals(target))return null;
        return peer.title()+" · "+QuickProfile.group(peer.id);
    }
    // Make a verified outgoing destination easy to redial. This never
    // authorizes incoming calls from the Mac to the phone.
    void rememberDestination(){
        if(macDestination()==null || peer.saved)return;
        peer.saved=true;
        store.remember(peer);
    }
    void thumbnail(Bitmap bitmap){
        if(!saved())return;
        try{store.thumbnail(peer,bitmap);app.progress("Miniatura guardada solo en este Android.");}
        catch(Exception failure){app.progress("No se pudo guardar la miniatura.");}
    }
    boolean listening(){return state!=State.OFF && state!=State.OPEN;}
    void abort(String reason){app.end(reason);}
    void close(){
        paused.clear();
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
