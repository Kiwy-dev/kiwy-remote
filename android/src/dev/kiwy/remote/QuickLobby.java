package dev.kiwy.remote;

import android.app.AlertDialog;
import android.app.KeyguardManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.graphics.Bitmap;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.widget.EditText;
import org.json.JSONObject;
import static dev.kiwy.remote.PairAPI.json;

/** Only an accepted, matching request id can initiate a Direct offer or answer. */
final class QuickLobby implements QuickSocket.Listener {
    static final String DEFAULT_ORIGIN="https://kiwy-remote-quick.kiwystudio.workers.dev";
    private enum State {OFF,CONNECTING,IDLE,DIALING,RING,WAIT_UNLOCK,CALLING,ACCEPTING,WAIT_OFFER,NEGOTIATING,OPEN}
    private final DirectActivity app;
    final boolean temporary;
    private long temporaryUntil;
    private final Runnable expireTemporary=()->abort("El ID temporal venció. Crea otro para recibir ayuda.");
    private final Handler main=new Handler(Looper.getMainLooper());
    private final Runnable timedOut=()->abort("Se agotó el tiempo de conexión. Inténtalo de nuevo.");
    private final QuickPause paused=new QuickPause();
    private final Runnable pauseExpired=()->abort("Se interrumpió la conexión. Mantén Kiwy en pantalla y vuelve a intentarlo.");
    private final Runnable unlockExpired=()->dismissPending(true);
    private final Runnable checkFocus=this::recheckFocus;
    // Only one activity can own or borrow the registered number at a time.
    private static boolean occupied;
    static boolean inUse(){return occupied;}
    private boolean ownsNumber,crossedDial;
    private QuickLockWait pending;
    private boolean optedIn,shown,retained,fromLock;
    private int focusRetries;
    private State state=State.OFF;
    private String origin,name,number,rid,target;
    private QuickProfile peer;
    private QuickStore store;
    private QuickSocket socket;
    private boolean automaticHost,offered,applied,autoAccepted;
    private String localTag;
    QuickLobby(DirectActivity context){
        app=context;
        temporary=app.getIntent().getBooleanExtra("temporary",false);
        android.content.SharedPreferences prefs=app.getSharedPreferences("quick",0);
        origin=prefs.getString("origin",DEFAULT_ORIGIN);name=temporary?"Asistencia temporal":prefs.getString("name","Android");
    }
    private QuickReceiver receiver;
    private void waitFor(long ms){main.removeCallbacks(timedOut);main.postDelayed(timedOut,ms);}
    void pause(){
        if(!listening())return;
        if(keepOnLock())return;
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
        if(!paused.resume(SystemClock.elapsedRealtime())){pauseExpired.run();return;}
        focused();
    }
    // Only the internal connect actions and an immutable notification can start a session.
    void take(QuickReceiver owner,QuickSocket live,String id,String dial,QuickReceiver.Request request){
        receiver=owner;socket=live;number=id;localTag=live.expectedTag;state=State.IDLE;
        if(request==null){dial(dial);return;}
        fromLock=request.locked && request.automatic;
        receive(live,request.event,request.automatic);
        if(state==State.RING)waitFor(Math.max(1,QuickLockWait.LIMIT_MS-(SystemClock.elapsedRealtime()-request.time)));
    }
    void start(String requestedOrigin,String dial){
        if(inUse()){abort("Ya hay una conexión de Kiwy abierta.");return;}
        occupied=ownsNumber=true;
        try{
            if(!QuickProfile.origin(origin).equals(requestedOrigin) ||
               !origin.equals(app.getSharedPreferences("quick",0).getString("approvedOrigin",null)))
                throw new IllegalArgumentException();
            String token=app.getIntent().getStringExtra("request");
            if(temporary){
                if(token!=null || dial!=null || QuickReceiver.enabled()){
                    abort("Detén la recepción en segundo plano para crear un ID temporal.");return;
                }
                // Receive only, with no permanent vault or address book.
                listen(null);return;
            }
            name=QuickProfile.clean(name);store=new QuickStore(app,origin);
            if(dial!=null)dial=QuickProfile.destination(dial,store.knownNumber());
            if(token!=null || QuickReceiver.enabled()){
                if(ShareSession.current!=null || (token!=null && !visible()) ||
                   !QuickReceiver.claim(this,origin,token,dial)){
                    String problem=token==null?"Espera a que el código esté disponible o revisa la solicitud pendiente.":"Esta solicitud ya no está disponible.";
                    if(token!=null)android.widget.Toast.makeText(app,problem,android.widget.Toast.LENGTH_SHORT).show();
                    abort(problem);
                }
                return;
            }
            listen(dial);
        }catch(IllegalArgumentException e){abort("Revisa los datos de conexión en Ajustes.");}
    }
    private void listen(String dial){
        if(!app.active || socket!=null || ShareSession.current!=null){abort("Cierra la asistencia activa antes de continuar.");return;}
        target=dial;state=State.CONNECTING;
        app.page(temporary?"Creando ID temporal…":dial==null?"Activando tu ID fijo…":"Conectando…");
        waitFor(16000);
        try{socket=new QuickSocket(this,store,origin,name);socket.connect();}
        catch(Exception|LinkageError error){abort("No se pudo abrir la conexión segura.");}
    }
    private void lobby(){
        if(temporary){
            temporaryUntil=SystemClock.elapsedRealtime()+600000L;
            main.postDelayed(expireTemporary,600000L);
            app.page("ID temporal");
            android.widget.TextView code=app.label(QuickProfile.group(number),30,true);
            code.setTextDirection(android.view.View.TEXT_DIRECTION_LTR);
            code.setTextIsSelectable(true);code.setSaveEnabled(false);
            code.setContentDescription(number.replace(""," ").trim());
            app.add(code,16);
            app.paragraph("Una sola solicitud · Válido durante 10 minutos");
            app.paragraph("Comparte este ID con quien te dará soporte. Mantén esta pantalla abierta. Tú decides si aceptas y qué compartes.");
            app.action("Desactivar ID temporal",false,()->abort("ID temporal desactivado."));
            app.receiving();return;
        }
        app.page("Recibir conexiones");
        QuickHome cards=new QuickHome(app,number);
        app.add(cards.local(true,()->abort("Código desactivado.")),12);
        int trusted=0;
        for(QuickProfile p:store.list())if(store.enabled(p)){
            trusted++;
            if(!optedIn && store.waitOnLock(p) && store.decision(p,number,localTag,true,true)==QuickTrust.Decision.ACCEPT)
                optedIn=true;
        }
        if(trusted>0)app.paragraph("Aceptación automática activa para "+trusted+(trusted==1?" equipo.":" equipos."));
        if(optedIn)app.paragraph("Deja esta pantalla abierta. Al bloquear el teléfono, las llamadas autorizadas pueden esperar hasta 55 segundos a que lo desbloquees.");
        app.add(cards.remote(this::dial),14);
        QuickDirectory.render(app,app.body(),store,false,this::dial,null,null);
        app.receiving();focused();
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
                    ".\n\nEste Android"+(store.prefs.getBoolean("hideFixed",false)?"":" ("+QuickProfile.group(own)+")")+" aceptará las próximas llamadas mientras esté desbloqueado y tengas el código activo en primer plano. La pantalla, el control y cada archivo seguirán pidiendo permiso. Puedes desmarcar esta opción en cualquier momento.")
                .setNegativeButton("Cancelar",null)
                .setPositiveButton("Activar",(d,i)->{
                    if(!app.active || store!=authorized || state!=before || !choice.isAttachedToWindow())return;
                    if(!store.allow(p,binding)){app.progress("No se pudo autorizar. Comprueba de nuevo la identidad.");return;}
                    choice.setChecked(true);
                    app.progress("Aceptación automática activada para "+p.title()+".");
                }).show();
        });
    }
    private boolean locked(){return locked(app);}
    static boolean locked(android.content.Context app){
        KeyguardManager guard=app.getSystemService(KeyguardManager.class);
        return guard.isDeviceLocked() || guard.isKeyguardLocked() ||
            !app.getSystemService(android.os.PowerManager.class).isInteractive();
    }
    private boolean visible(){
        return app.active && app.hasWindowFocus() && !app.isFinishing() && !locked();
    }
    // Only retain a socket that was already listening on the visible receive page.
    boolean keepOnLock(){
        main.removeCallbacks(checkFocus);focusRetries=0;
        if(!shown || !optedIn || app.isFinishing() || !locked() ||
           (state!=State.IDLE && state!=State.WAIT_UNLOCK)){retained=false;return false;}
        retained=true;
        main.removeCallbacks(pauseExpired);
        // A ring may have arrived between onPause and the keyguard becoming visible.
        if(!paused.resume(SystemClock.elapsedRealtime())){retained=false;return false;}
        boolean keep=state==State.IDLE || state==State.WAIT_UNLOCK;
        if(!keep)retained=false;
        return keep;
    }
    private boolean lockAutoAllowed(){
        return automaticHost && store.waitOnLock(peer) && origin.equals(store.prefs.getString("approvedOrigin",null));
    }
    private boolean authorizedOnLock(){
        return lockAutoAllowed() &&
            store.decision(peer,number,localTag,true,true)==QuickTrust.Decision.ACCEPT;
    }
    private void syncRetention(){
        if(state!=State.IDLE || !retained)return;
        boolean isLocked=locked();
        boolean vis=app.active && app.hasWindowFocus() && !app.isFinishing() && !isLocked;
        if(vis)shown=true;
        if(!QuickSessionPolicy.keepIdleRetention(retained,vis,isLocked,app.isFinishing())){
            retained=false;focusRetries=0;main.removeCallbacks(checkFocus);
        }
    }
    void focused(){
        focusRetries=0;
        recheckFocus();
    }
    private void recheckFocus(){
        main.removeCallbacks(checkFocus);
        if(state==State.IDLE){
            boolean active=app.active,hasFocus=app.hasWindowFocus(),finishing=app.isFinishing(),isLocked=locked();
            boolean vis=active && hasFocus && !finishing && !isLocked;
            if(vis)shown=true;
            retained=QuickSessionPolicy.keepIdleRetention(retained,vis,isLocked,finishing);
            if(!retained){focusRetries=0;return;}
            if(QuickSessionPolicy.retryIdleFocus(retained,active,hasFocus,finishing,isLocked,focusRetries)){
                focusRetries++;
                main.postDelayed(checkFocus,250);
            }
            return;
        }
        if(state!=State.WAIT_UNLOCK)return;
        try{
            boolean allowed=socket!=null && socket.isOpen() && !socket.ended && !temporary &&
                store!=null && peer!=null && number!=null && localTag!=null &&
                QuickSessionPolicy.mayAuto(automaticHost,temporary,authorizedOnLock());
            boolean active=app.active,hasFocus=app.hasWindowFocus(),finishing=app.isFinishing();
            boolean vis=active && hasFocus && !finishing && !locked();
            QuickLockWait.Result result=pending.check(SystemClock.elapsedRealtime(),rid,store.proofFor(peer),allowed,vis);
            if(result==QuickLockWait.Result.REJECT){dismissPending(true);return;}
            if(QuickSessionPolicy.retryUnlockFocus(result==QuickLockWait.Result.WAIT,active,hasFocus,finishing)){
                // Some devices deliver focus just before the keyguard disappears; QuickLockWait bounds the wait.
                main.postDelayed(checkFocus,250);
                return;
            }
            if(result==QuickLockWait.Result.WAIT)return;
            clearPending();retained=false;fromLock=true;
            acceptTrusted();
        }catch(IllegalStateException changed){abort("Se canceló la llamada al cambiar la autorización.");}
    }
    private void notifyPending(){
        try{
            NotificationManager manager=app.getSystemService(NotificationManager.class);
            if(!manager.areNotificationsEnabled() || (android.os.Build.VERSION.SDK_INT>=33 &&
               app.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)!=android.content.pm.PackageManager.PERMISSION_GRANTED))return;
            String channel="kiwy.waiting";
            manager.createNotificationChannel(new NotificationChannel(channel,"Llamadas en espera",NotificationManager.IMPORTANCE_LOW));
            manager.notify(738,new Notification.Builder(app,channel).setSmallIcon(android.R.drawable.ic_menu_call)
                .setContentTitle("Kiwy Remote").setContentText("Llamada en espera. Desbloquea para conectar.")
                .setVisibility(Notification.VISIBILITY_PRIVATE).setTimeoutAfter(QuickLockWait.LIMIT_MS).build());
        }catch(SecurityException ignored){/* The notification is optional. */}
    }
    private void clearPending(){
        if(pending==null)return;
        pending=null;focusRetries=0;
        main.removeCallbacks(unlockExpired);main.removeCallbacks(checkFocus);
        try{app.getSystemService(NotificationManager.class).cancel(738);}catch(SecurityException ignored){}
    }
    private void dismissPending(boolean reject){
        if(state!=State.WAIT_UNLOCK)return;
        clearPending();
        String request=rid;
        rid=null;peer=null;automaticHost=false;state=State.IDLE;
        if(reject)send(json("t","reject","rid",request));
    }
    private void acceptTrusted(){
        autoAccepted=true;state=State.ACCEPTING;
        if(!stillAuthorized())return;
        app.autoIndicator("Llamada automática · "+peer.title()+" · "+QuickProfile.group(peer.id));
        app.page("Aceptando equipo de confianza");
        app.paragraph("Puedes cancelar la conexión. Compartir pantalla o archivos sigue requiriendo permiso.");
        waitFor(60000);send(json("t","accept","rid",rid));
    }
    private boolean trusted(){
        if(temporary || store==null || peer==null || number==null || localTag==null)return false;
        return fromLock?authorizedOnLock():
            store.decision(peer,number,localTag,automaticHost,true)==QuickTrust.Decision.ACCEPT;
    }
    private boolean stillAuthorized(){
        return !autoAccepted || checkAutoTrust();
    }
    private boolean checkAutoTrust(){
        if(!visible()){abort("Se canceló la aceptación automática.");return false;}
        boolean trusted;
        try{trusted=trusted();}
        catch(IllegalStateException unreadable){abort("No se pudo verificar la identidad guardada.");return false;}
        if(!QuickSessionPolicy.mayAuto(automaticHost,temporary,trusted)){
            abort("Se canceló la aceptación automática.");return false;
        }
        return true;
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
    @Override public void failed(QuickSocket source,String reason){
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
    @Override public void message(QuickSocket source,JSONObject event){
        if(source!=socket || !listening())return;
        String t=event.optString("t");
        // The server can route a ring just before it reads our outgoing call.
        // Consume only that call's busy reply, even if the ring is deferred by onPause.
        if(state==State.DIALING && "ring".equals(t) && event.optString("rid").matches("[a-f0-9]{32}"))
            crossedDial=true;
        if(crossedDial && "error".equals(t) && "busy".equals(event.optString("reason"))){
            crossedDial=false;return;
        }
        syncRetention();
        // While locked, handle just the lobby protocol. No SDP, link or data is opened.
        if(state==State.WAIT_UNLOCK || (state==State.IDLE && (retained || locked()))){
            receive(source,event,false);return;
        }
        // A cancellation must win over a deferred answer or channel opening.
        if(!app.active && !"error".equals(t) && !("end".equals(t) && event.optString("rid").equals(rid))){
            defer(()->receive(source,event,false));return;
        }
        receive(source,event,app.active);
    }
    private void receive(QuickSocket source,JSONObject event,boolean live){
        if(source!=socket || !listening() || app.isFinishing())return;
        syncRetention();
        String t=event.optString("t"),request=event.optString("rid");
        try{
            if("error".equals(t)){
                if(state==State.IDLE && "expired".equals(event.optString("reason")))return;
                abort(error(event.optString("reason")));return;
            }
            if("hello".equals(t) && state==State.CONNECTING){
                String tag=event.getString("tag");number=event.getString("id");
                if(!tag.equals(source.expectedTag) || !number.equals(QuickProfile.number(tag)))throw new IllegalArgumentException();
                localTag=tag;if(!temporary)store.receivedNumber(number);
                state=State.IDLE;main.removeCallbacks(timedOut);
                if(number.equals(target)){abort("Es tu propio código. Usa el del otro equipo.");return;}
                if(target!=null)dial(target);else lobby();
                return;
            }
            if(!request.matches("[a-f0-9]{32}"))return;
            if(state==State.WAIT_UNLOCK){
                if("end".equals(t) && request.equals(rid))dismissPending(false);
                return;
            }
            if(state==State.DIALING && "ring".equals(t)){
                // Choosing a destination never grants consent to a simultaneous incoming call.
                if(locked()){rid=request;abort("Se canceló la llamada al bloquear el teléfono.");return;}
                target=null;state=State.IDLE;live=false;
            }
            if(("ring".equals(t) && state==State.IDLE) || ("calling".equals(t) && state==State.DIALING)){
                JSONObject o=event.getJSONObject("peer");
                peer=new QuickProfile(o.getString("id"),o.getString("tag"),o.getString("name"),o.getString("platform"));
                automaticHost="ring".equals(t);
                if(peer.id.equals(number) || !automaticHost && !peer.id.equals(target))throw new IllegalArgumentException();
                rid=request;
                QuickTrust.Decision choice=QuickTrust.Decision.ASK;
                boolean trusted=false;
                if(temporary){
                    if(!automaticHost || locked()){abort("Se canceló la solicitud temporal.");return;}
                    if(SystemClock.elapsedRealtime()>=temporaryUntil){expireTemporary.run();return;}
                }else{
                    try{store.check(peer);}catch(IllegalStateException changed){rejectIdentity();return;}
                    choice=store.decision(peer,number,localTag,automaticHost,state==State.IDLE);
                    trusted=choice==QuickTrust.Decision.ACCEPT;
                }
                if(choice==QuickTrust.Decision.REJECT){rejectIdentity();return;}
                boolean mayAuto=QuickSessionPolicy.mayAuto(automaticHost,temporary,trusted);
                if(!temporary && automaticHost && (retained || locked())){
                    state=State.WAIT_UNLOCK;
                    if(!shown || !optedIn || !mayAuto || !lockAutoAllowed()){
                        dismissPending(true);return;
                    }
                    pending=new QuickLockWait(SystemClock.elapsedRealtime(),rid,store.proofFor(peer));
                    main.postDelayed(unlockExpired,QuickLockWait.LIMIT_MS);
                    notifyPending();focused();return;
                }
                // Ordinary pauses still require explicit confirmation.
                if(live && mayAuto && visible()){
                    acceptTrusted();return;
                }
                state=automaticHost?State.RING:State.CALLING;
                app.page(temporary?"Solicitud de soporte":automaticHost?"Llamada entrante":"Esperando respuesta");
                app.add(app.label(QuickProfile.group(peer.id),24,true),12);
                app.paragraph("Nombre indicado por el equipo · "+peer.name+" · "+peer.platform);
                if(peer.saved)app.paragraph("Guardado como "+peer.title());
                app.paragraph("Aceptar conecta los equipos. El envío de archivos, la pantalla y el control requieren permisos separados.");
                if(automaticHost){
                    app.action("Aceptar",true,()->{
                        if(state!=State.RING || !visible())return;
                        if(temporary && SystemClock.elapsedRealtime()>=temporaryUntil){expireTemporary.run();return;}
                        main.removeCallbacks(expireTemporary);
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
                if(!stillAuthorized())return;
                applied=true;app.link.accept(event.getString("code"));return;
            }
        }catch(IllegalStateException changed){abort("Cambió la identidad del número. Confirma con su dueño antes de olvidar el registro.");}
        catch(Exception malformed){abort("La identidad o respuesta del servidor no es válida.");}
    }
    void signal(String code,boolean invitation){
        if(!app.active){defer(()->signal(code,invitation));return;}
        if(!stillAuthorized())return;
        if(state!=State.NEGOTIATING || offered || invitation!=automaticHost){abort("Solicitud no válida.");return;}
        offered=true;send(json("t",invitation?"offer":"answer","rid",rid,"code",code));
    }
    void open(){
        if(!app.active){defer(this::open);return;}
        if(!stillAuthorized())return;
        // Only true after stillAuthorized() validated auto-trust in this transition.
        boolean trusted=autoAccepted;
        boolean exchanged=offered && (!automaticHost || applied);
        boolean mayOpen=QuickSessionPolicy.mayOpen(automaticHost,temporary,trusted,autoAccepted,state==State.NEGOTIATING,exchanged);
        if(!mayOpen || rid==null || peer==null || app.link==null || app.link.host!=automaticHost){
            abort("Solicitud no autorizada.");return;
        }
        state=State.OPEN;main.removeCallbacks(timedOut);
        QuickSocket old=socket;socket=null;
        if(old!=null){
            try{old.send(json("t","done","rid",rid).toString());}catch(RuntimeException ignored){}
            old.retire();
        }
        app.link.confirm();
    }
    boolean verified(){
        if(!stillAuthorized())return false;
        // Only true after stillAuthorized() validated auto-trust in this transition.
        boolean trusted=autoAccepted;
        boolean linkVerified=app.link!=null && app.link.ready() && app.link.host==automaticHost;
        boolean openState=state==State.OPEN && peer!=null && rid!=null &&
            (temporary || (store!=null && number!=null && localTag!=null));
        boolean exchanged=offered && (!automaticHost || applied);
        QuickSessionPolicy policy=QuickSessionPolicy.evaluate(
            automaticHost,temporary,trusted,autoAccepted,state==State.NEGOTIATING,exchanged,linkVerified);
        if(!openState || !policy.mayFinish){
            abort("No se pudo verificar la conexión.");return false;
        }
        if(policy.mayRemember){
            peer.time=System.currentTimeMillis();
            if(autoAccepted)store.remember(peer);
            else store.verified(peer,number,localTag);
        }
        return true;
    }
    void save(){if(!temporary && state==State.OPEN && peer!=null)edit(peer);}
    VideoProfile videoProfile(){
        return !temporary && state==State.OPEN && peer!=null?VideoProfile.parse(peer.videoProfile):null;
    }
    void rememberVideo(VideoProfile value){
        if(temporary || state!=State.OPEN || peer==null)return;
        QuickProfile stored=store.find(peer.id);
        if(stored==null || !stored.tag.equals(peer.tag))return;
        peer.videoProfile=stored.videoProfile=value.wire();
        store.remember(stored);
    }
    boolean saved(){return !temporary && state==State.OPEN && peer!=null && peer.saved;}
    String macDestination(){
        if(state!=State.OPEN || automaticHost || peer==null || !"macos".equals(peer.platform) || !peer.id.equals(target))return null;
        return peer.title()+" · "+QuickProfile.group(peer.id);
    }
    // Make a verified outgoing destination easy to redial. This never
    // authorizes incoming calls from the Mac to the phone.
    void rememberDestination(){
        if(temporary || store==null || !visible() || macDestination()==null || peer.saved)return;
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
        if(ownsNumber)occupied=ownsNumber=false;
        crossedDial=false;
        clearPending();
        optedIn=shown=retained=fromLock=false;
        focusRetries=0;
        paused.clear();
        main.removeCallbacksAndMessages(null);
        if(socket!=null){
            QuickSocket old=socket;socket=null;
            if(rid!=null && old.isOpen())try{old.send(json("t","cancel","rid",rid).toString());}catch(RuntimeException ignored){}
            old.retire();
        }
        if(receiver!=null){receiver.released();receiver=null;}
        peer=null;target=rid=number=localTag=null;autoAccepted=false;app.autoIndicator(null);
        offered=applied=automaticHost=false;state=State.OFF;
    }
}
