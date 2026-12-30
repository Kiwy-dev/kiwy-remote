package dev.kiwy.remote;

import android.app.*;
import android.content.*;
import android.content.pm.ServiceInfo;
import android.os.*;
import android.widget.Toast;
import java.util.UUID;
import org.json.JSONObject;
import static dev.kiwy.remote.PairAPI.json;

/** Voluntary foreground listener. It only signals requests, never accepts one or starts capture. */
public final class QuickReceiver extends Service implements QuickSocket.Listener {
    private static final String STATUS="kiwy.listening",REQUESTS="kiwy.requests";
    private static final int STATUS_ID=743,RING_ID=744;
    private static QuickReceiver running;
    private static String starting;
    private static Runnable observer;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final Runnable expire=this::reject;
    private final Runnable timeout=this::retry;
    private NotificationManager notifications;
    private QuickStore store;
    private QuickSocket socket;
    private String origin,number;
    private int backoff=2;
    private boolean borrowed;
    private Request pending;

    static final class Request {
        final String token=UUID.randomUUID().toString();
        final long time=SystemClock.elapsedRealtime();
        final String rid;
        final JSONObject event;
        final QuickProfile peer;
        final boolean automatic,locked;
        Request(JSONObject data,QuickProfile caller,boolean auto,boolean locked){
            event=data;rid=data.optString("rid");peer=caller;automatic=auto;this.locked=locked;
        }
    }
    static boolean enabled(){return starting!=null || running!=null;}
    static boolean ready(){return running!=null && running.number!=null;}
    static void observe(Runnable action){observer=action;}
    static void forget(Runnable action){if(observer==action)observer=null;}
    private static void changed(){if(observer!=null)observer.run();}
    // Reserve the listener on the main thread before Android delivers the start intent.
    static boolean enable(Context app,String origin){
        if(enabled())return true;
        if(QuickLobby.inUse())return false;
        starting=UUID.randomUUID().toString();
        try{
            Intent intent=new Intent(app,QuickReceiver.class).setAction("start")
                .putExtra("origin",origin).putExtra("activation",starting);
            if(app.startForegroundService(intent)==null)throw new IllegalStateException();
        }catch(IllegalStateException|SecurityException unavailable){starting=null;return false;}
        changed();return true;
    }
    static void disable(Context app){
        if(starting!=null){starting=null;changed();}
        if(running!=null)running.shutdown();
        else app.stopService(new Intent(app,QuickReceiver.class));
    }
    static void rename(){
        if(running!=null && !running.borrowed)running.retry();
    }
    static boolean canNotify(Context app){
        NotificationManager manager=app.getSystemService(NotificationManager.class);
        if(!manager.areNotificationsEnabled())return false;
        for(String channel:new String[]{STATUS,REQUESTS}){
            NotificationChannel c=manager.getNotificationChannel(channel);
            if(c!=null && c.getImportance()==NotificationManager.IMPORTANCE_NONE)return false;
        }
        return true;
    }
    @Override public IBinder onBind(Intent intent){return null;}
    @Override public void onCreate(){
        super.onCreate();
        notifications=getSystemService(NotificationManager.class);
        notifications.createNotificationChannel(new NotificationChannel(STATUS,"Recepción en segundo plano",NotificationManager.IMPORTANCE_LOW));
        notifications.createNotificationChannel(new NotificationChannel(REQUESTS,"Solicitudes de conexión",NotificationManager.IMPORTANCE_HIGH));
    }
    @Override public int onStartCommand(Intent intent,int flags,int startId){
        String action=intent==null?null:intent.getAction();
        if("stop".equals(action)){
            if(running==this)shutdown();else stopSelf(startId);
            return START_NOT_STICKY;
        }
        if("reject".equals(action)){
            if(pending!=null && pending.token.equals(intent.getStringExtra("request")))reject();
            if(running!=this)stopSelf(startId);
            return START_NOT_STICKY;
        }
        if(running==this)return START_NOT_STICKY;
        if(!"start".equals(action) || starting==null || !starting.equals(intent.getStringExtra("activation"))){
            stopSelf(startId);return START_NOT_STICKY;
        }
        starting=null;borrowed=false;backoff=2;
        try{
            origin=QuickProfile.origin(intent.getStringExtra("origin"));
            store=new QuickStore(this,origin);
            if(!authorized())throw new IllegalStateException();
            Notification n=status("Conectando…");
            if(Build.VERSION.SDK_INT>=34)startForeground(STATUS_ID,n,ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
            else startForeground(STATUS_ID,n);
            running=this;changed();connect();
        }catch(RuntimeException unavailable){
            Toast.makeText(this,"No se pudo activar la recepción. Revisa las notificaciones de Kiwy.",Toast.LENGTH_LONG).show();
            shutdown();
        }
        return START_NOT_STICKY;
    }
    private boolean authorized(){
        return canNotify(this) && origin.equals(store.prefs.getString("origin",QuickLobby.DEFAULT_ORIGIN)) &&
            origin.equals(store.prefs.getString("approvedOrigin",null));
    }
    private PendingIntent serviceAction(String action,Request request){
        Intent i=new Intent(this,QuickReceiver.class).setAction(action);
        if(request!=null)i.setData(android.net.Uri.fromParts("kiwy-request",request.token,null)).putExtra("request",request.token);
        return PendingIntent.getService(this,0,i,PendingIntent.FLAG_IMMUTABLE);
    }
    private Notification status(String message){
        return new Notification.Builder(this,STATUS).setSmallIcon(android.R.drawable.ic_menu_call)
            .setContentTitle("Kiwy Remote · Segundo plano").setContentText(message)
            .setCategory(Notification.CATEGORY_SERVICE).setOngoing(true).setOnlyAlertOnce(true)
            .addAction(new Notification.Action.Builder(null,"Detener",serviceAction("stop",null)).build()).build();
    }
    private void update(String message){
        if(running!=this)return;
        notifications.notify(STATUS_ID,status(message));changed();
    }
    private void connect(){
        if(running!=this || borrowed || socket!=null)return;
        if(!authorized()){shutdown();return;}
        try{
            socket=new QuickSocket(this,store,origin,QuickProfile.clean(store.prefs.getString("name","Android")));
            main.postDelayed(timeout,16000);socket.connect();
        }catch(RuntimeException|LinkageError failure){retry();}
    }
    private void retry(){
        if(running!=this || borrowed)return;
        clear();update("Sin conexión. Reintentando…");
        main.postDelayed(this::connect,backoff*1000L);
        backoff=Math.min(60,backoff*2);
    }
    @Override public void failed(QuickSocket source,String message){
        if(source!=socket)return;
        if(!source.identityFailed){retry();return;}
        Toast.makeText(this,message,Toast.LENGTH_LONG).show();
        shutdown();
    }
    @Override public void message(QuickSocket source,JSONObject event){
        if(source!=socket || running!=this || borrowed)return;
        if(!authorized()){shutdown();return;}
        String type=event.optString("t"),rid=event.optString("rid");
        try{
            if("error".equals(type)){
                if(!"expired".equals(event.optString("reason")))retry();
                return;
            }
            if("hello".equals(type) && number==null){
                String tag=event.getString("tag"),id=event.getString("id");
                if(!tag.equals(source.expectedTag) || !QuickProfile.number(tag).equals(id)){shutdown();return;}
                number=id;store.receivedNumber(id);backoff=2;main.removeCallbacks(timeout);
                update("Disponible para recibir solicitudes");return;
            }
            if("end".equals(type) && pending!=null && pending.rid.equals(rid)){clearRequest();return;}
            if(!"ring".equals(type) || pending!=null || number==null || !rid.matches("[a-f0-9]{32}"))return;
            JSONObject o=event.getJSONObject("peer");
            QuickProfile peer=new QuickProfile(o.getString("id"),o.getString("tag"),o.getString("name"),o.getString("platform"));
            if(peer.id.equals(number) || ShareSession.current!=null){decline(rid);return;}
            try{store.check(peer);}catch(IllegalStateException changed){store.invalidate(peer);decline(rid);return;}
            QuickTrust.Decision decision=store.decision(peer,number,source.expectedTag,true,true);
            if(decision==QuickTrust.Decision.REJECT){store.invalidate(peer);decline(rid);return;}
            boolean locked=QuickLobby.locked(this);
            boolean automatic=QuickSessionPolicy.mayAuto(true,false,decision==QuickTrust.Decision.ACCEPT) && (!locked || store.waitOnLock(peer));
            pending=new Request(event,peer,automatic,locked);
            main.postDelayed(expire,QuickLockWait.LIMIT_MS);
            alert(pending);
        }catch(Exception invalid){retry();}
    }
    private void alert(Request request){
        Intent i=new Intent(this,DirectActivity.class).putExtra("quick",true).putExtra("origin",origin)
            .putExtra("request",request.token).setAction("review."+request.token);
        PendingIntent review=PendingIntent.getActivity(this,0,i,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_ONE_SHOT);
        PendingIntent reject=serviceAction("reject",request);
        String title=request.automatic?"Conectar con "+request.peer.title():"Solicitud de conexión";
        String detail=request.automatic?"Toca para conectar y elegir qué compartir.":request.peer.title()+" · Toca para revisar los permisos.";
        notifications.notify(RING_ID,new Notification.Builder(this,REQUESTS).setSmallIcon(android.R.drawable.ic_menu_call)
            .setContentTitle(title).setContentText(detail).setContentIntent(review).setDeleteIntent(reject)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setTimeoutAfter(QuickLockWait.LIMIT_MS)
            .addAction(new Notification.Action.Builder(null,request.automatic?"Conectar":"Revisar",review).build())
            .addAction(new Notification.Action.Builder(null,"Rechazar",reject).build()).build());
    }
    private void decline(String rid){
        try{socket.send(json("t","reject","rid",rid).toString());}catch(RuntimeException lost){retry();}
    }
    private void reject(){
        if(pending==null)return;
        String rid=pending.rid;clearRequest();decline(rid);
    }
    private void clearRequest(){
        pending=null;main.removeCallbacks(expire);notifications.cancel(RING_ID);
    }
    // Transfer on the main thread only. A stale notification must never open a later call.
    static boolean claim(QuickLobby lobby,String origin,String token,String dial){
        QuickReceiver r=running;
        if(r==null || r.borrowed || !origin.equals(r.origin) || !r.authorized() ||
           r.number==null || r.socket==null || !r.socket.isOpen() || r.socket.ended)return false;
        Request request=r.pending;
        if(token!=null){
            if(dial!=null || request==null || !request.token.equals(token))return false;
            if(SystemClock.elapsedRealtime()-request.time>=QuickLockWait.LIMIT_MS){r.reject();return false;}
            if(request.automatic && (!QuickSessionPolicy.mayAuto(true,false,
                r.store.decision(request.peer,r.number,r.socket.expectedTag,true,true)==QuickTrust.Decision.ACCEPT) ||
                request.locked && !r.store.waitOnLock(request.peer))){r.reject();return false;}
        }else if(request!=null || dial==null)return false;
        r.borrowed=true;
        QuickSocket live=r.socket;r.socket=null;
        String id=r.number;r.number=null;
        live.handOff(lobby);
        r.clearRequest();r.update("Recepción en pausa durante la conexión");
        lobby.take(r,live,id,dial,request);
        return true;
    }
    void released(){
        if(running!=this || !borrowed)return;
        borrowed=false;update("Conectando…");
        main.postDelayed(this::connect,750);
    }
    private void clear(){
        main.removeCallbacksAndMessages(null);clearRequest();
        if(socket!=null){socket.retire();socket=null;}
        number=null;
    }
    private void shutdown(){
        clear();
        if(running==this)running=null;
        changed();
        stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();
    }
    @Override public void onDestroy(){
        clear();
        if(running==this){running=null;changed();}
        super.onDestroy();
    }
}
