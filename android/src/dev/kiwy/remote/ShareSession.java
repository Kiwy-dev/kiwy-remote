package dev.kiwy.remote;

import android.os.*;
import java.util.concurrent.*;
import java.util.function.Consumer;
import org.json.JSONObject;
import org.json.JSONArray;
import static dev.kiwy.remote.PairAPI.*;

/** Exactly one revocable foreground assistance. All state changes on main. */
final class ShareSession {
    static ShareSession current;
    final String origin;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final ExecutorService io=Executors.newSingleThreadExecutor();
    private final Runnable expiry=()->stop("La sesión venció.");
    private final Runnable timeout=()->stop(isDirect()?"No llegó imagen. Prueba otra red.":"No llegó imagen. Prueba otra red o revisa TURN.");
    String peer,check,pin,invite,token,message;
    boolean approved,ready,canControl,control,sharing,connected,starting,directParallel;
    private boolean confirming,received;
    private long deadline;
    private JSONArray servers;
    ShareProjection service;
    Consumer<String> ui;
    private ShareMedia media;
    private Consumer<String> directOffer,directEnd;

    /** Only a mutually verified direct link may supply the media signaling path. */
    void startDirect(String name,JSONArray ice,boolean allowInput,Consumer<String> offer,Consumer<String> end){
        startDirect(name,ice,allowInput,false,offer,end);
    }
    void startDirect(String name,JSONArray ice,boolean allowInput,boolean parallel,Consumer<String> offer,Consumer<String> end){
        if(current!=null || origin!=null)throw new IllegalStateException();
        current=this;peer=name;servers=ice;canControl=allowInput;directParallel=parallel;ready=true;
        directOffer=offer;directEnd=end;
        change("Conexión directa verificada. Elige qué quieres compartir.");
    }
    boolean directVideo(VideoProfile value){
        return this==current && isDirect() && directOffer!=null && received && media!=null && media.applyVideo(value);
    }
    void directAnswer(String sdp){
        if(this!=current || directOffer==null || received || media==null)return;
        received=true;media.answer(sdp);
    }
    ShareSession(String host){origin=host;}
    boolean isDirect(){return origin==null;}
    boolean isDirectAnswered(){return received;}
    void start(String name){
        if(current!=null)return;
        current=this;
        change("Creando una invitación…");
        post("rooms",json("name",name,"platform","android","control",true),r->{
            String key=r.optString("token");
            if(!key.matches("[A-Za-z0-9_-]{43}")){stop("El servidor devolvió datos no válidos.");return;}
            token=key;pin=r.optString("code");invite=r.optString("invite");
            if(!pin.matches("[0-9]{12}") || !invite.matches("[A-Za-z0-9_-]{32}")){stop("Invitación incorrecta.");return;}
            change("En el otro equipo, abre Asistencia sin VPN y usa el QR o el servidor y los 12 dígitos.");
            poll();
        });
    }
    private void change(String text){
        if(current!=this)return;
        message=text;
        if(ui!=null)ui.accept(text);
    }
    private void post(String route,JSONObject data,Consumer<JSONObject> action){
        if(current!=this)return;
        String key=token;
        io.execute(()->{
            try{
                JSONObject result=request(origin,route,key,data);
                main.post(()->{
                    if(current==this)action.accept(result);
                    else if("rooms".equals(route))revoke(origin,result.optString("token"));
                });
            }catch(Exception e){main.post(()->stop("La asistencia terminó. Comprueba el servidor, la red y la vigencia del código."));}
        });
    }
    void confirm(){if(check!=null){confirming=true;change("Confirmando los números…");}}
    private void poll(){
        if(current!=this)return;
        boolean send=confirming && !approved;
        post(send?"approve":"state",json("received",received),r->{
            if(send)approved=true;
            String phase=r.optString("status");
            if(phase.equals("ready"))main.removeCallbacks(expiry);
            else{
                long until=r.optLong("expires");
                long remaining=until*1000L-System.currentTimeMillis();
                if(remaining<1 || remaining>1900000){stop("La invitación venció. Comprueba la hora del dispositivo.");return;}
                if(deadline!=until){deadline=until;main.removeCallbacks(expiry);main.postDelayed(expiry,remaining);}
            }
            if(phase.equals("verify") || phase.equals("ready")){
                String other=r.optString("peer"),digits=r.optString("check");
                if(other.isEmpty() || other.length()>64 || other.matches("(?s).*[\\p{Cc}\\p{Cf}].*") ||
                   !digits.matches("[0-9]{6}") || (peer!=null && (!peer.equals(other)||!check.equals(digits)))){
                    stop("Cambió el equipo. Crea otra invitación.");return;
                }
                if(peer==null){
                    pin=invite=null;peer=other;check=digits;
                    change("Comprueba que ambos equipos ven los mismos seis dígitos. Si no coinciden, sal.");
                }
                if(approved && phase.equals("ready")){
                    if(!ready){
                        servers=r.optJSONArray("ice");canControl=r.optBoolean("peerControl");ready=true;
                        change("Elige qué quieres compartir. Puedes detenerlo en la notificación de Kiwy.");
                    }
                    String answer=r.optString("sdp");
                    if(!received && !answer.isEmpty() && media!=null){
                        received=true;media.answer(answer);
                    }
                }else if(approved && !"Esperando al otro equipo…".equals(message))change("Esperando al otro equipo…");
            }else if(!phase.equals("waiting") || peer!=null){stop("Ya no está disponible la sesión.");return;}
            if(current==this)main.postDelayed(this::poll,1500);
        });
    }
    void begin(ShareProjection projection,android.content.Intent grant,boolean input){
        if(current!=this || !ready || sharing || !starting){projection.stopSelf();return;}
        service=projection;
        control=input && canControl && AttendedGestures.available();
        sharing=true;
        change("Preparando la pantalla…");
        main.postDelayed(timeout,45000);
        media=new ShareMedia(this);
        try{media.start(projection,grant,servers,control);}
        catch(RuntimeException|LinkageError e){stop("Android no pudo compartir la pantalla. Vuelve a autorizar la captura.");}
    }
    void offer(String sdp){
        if(current!=this)return;
        if(directOffer!=null){directOffer.accept(sdp);return;}
        post("signal",json("type","offer","sdp",sdp),r->{
            if(!r.optBoolean("ok"))stop("El servidor no aceptó la sesión.");
        });
    }
    void connected(){
        if(current!=this)return;
        connected=true;main.removeCallbacks(timeout);
        refresh();
    }
    private void refresh(){
        if(service!=null)service.update();
        change(control?"Control autorizado. Abre la app en la que necesitas ayuda.":"Compartiendo solo imagen. Puedes cambiar de app.");
    }
    void revokeControl(){
        if(!control)return;
        control=false;AttendedGestures.end();
        if(media!=null)media.revoke();
        refresh();
    }
    void stop(String reason){
        if(current!=this)return;
        current=null;connected=false;control=false;sharing=false;
        main.removeCallbacksAndMessages(null);io.shutdown();AttendedGestures.end();
        if(media!=null){media.close();media=null;}
        if(service!=null){service.stopForeground(true);service.stopSelf();service=null;}
        revoke(origin,token);token=invite=pin=check=null;
        if(ui!=null)ui.accept(reason);
        ui=null;
        if(directEnd!=null){
            Consumer<String> end=directEnd;directEnd=directOffer=null;end.accept(reason);
        }
    }
}
