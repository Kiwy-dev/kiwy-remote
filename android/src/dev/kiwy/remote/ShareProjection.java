package dev.kiwy.remote;

import android.app.*;
import android.content.*;
import android.content.res.Configuration;
import android.os.*;
import android.content.pm.ServiceInfo;

/** No boot path or auto restart. Requires fresh, local projection consent. */
public final class ShareProjection extends Service {
    private static final String CHANNEL="kiwy.assistance",STOP="end",VIEW="view-only";
    private static final int ID=734;
    private ShareSession owner;
    private final BroadcastReceiver lock=new BroadcastReceiver(){
        public void onReceive(Context context,Intent event){
            if(owner!=null && owner==ShareSession.current)owner.stop("Pantalla bloqueada. Asistencia finalizada.");
        }
    };
    public IBinder onBind(Intent i){return null;}
    @Override public void onCreate(){
        super.onCreate();
        getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel(CHANNEL,"Asistencia activa",NotificationManager.IMPORTANCE_DEFAULT));
        registerReceiver(lock,new IntentFilter(Intent.ACTION_SCREEN_OFF));
    }
    @Override public int onStartCommand(Intent intent,int flags,int id){
        if(intent!=null && (STOP.equals(intent.getAction()) || VIEW.equals(intent.getAction()))){
            if(owner!=null && owner==ShareSession.current){
                if(STOP.equals(intent.getAction()))owner.stop("Asistencia detenida.");
                else owner.revokeControl();
            }else stopSelf();
            return START_NOT_STICKY;
        }
        owner=ShareSession.current;
        if(owner==null || intent==null || !owner.starting || intent.getAction()!=null){stopSelf();return START_NOT_STICKY;}
        Intent grant=intent.getParcelableExtra("projection");
        if(grant==null){stopSelf();return START_NOT_STICKY;}
        try{
            if(Build.VERSION.SDK_INT>=29)startForeground(ID,notification(),ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);
            else startForeground(ID,notification());
            owner.begin(this,grant,intent.getBooleanExtra("control",false));
            update();
        }catch(RuntimeException e){owner.stop("No se pudo iniciar la pantalla compartida. Revisa los permisos de Android.");stopSelf();}
        return START_NOT_STICKY;
    }
    private PendingIntent action(String action){
        return PendingIntent.getService(this,ID,new Intent(this,ShareProjection.class).setAction(action),PendingIntent.FLAG_IMMUTABLE);
    }
    private Notification notification(){
        Notification.Builder n=new Notification.Builder(this,CHANNEL)
            .setSmallIcon(android.R.drawable.ic_menu_view).setOngoing(true).setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setContentTitle("Kiwy · Compartiendo pantalla")
            .setContentText(owner.control?"Control permitido · "+owner.peer:"Solo imagen · "+owner.peer)
            .setContentIntent(PendingIntent.getActivity(this,ID,new Intent(this,ShareActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP|Intent.FLAG_ACTIVITY_SINGLE_TOP),PendingIntent.FLAG_IMMUTABLE))
            .addAction(new Notification.Action.Builder(null,"Detener",action(STOP)).build());
        if(owner.control)n.addAction(new Notification.Action.Builder(null,"Retirar control",action(VIEW)).build());
        if(Build.VERSION.SDK_INT>=31)n.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
        return n.build();
    }
    void update(){if(owner!=null && owner==ShareSession.current)getSystemService(NotificationManager.class).notify(ID,notification());}
    @Override public void onConfigurationChanged(Configuration c){
        super.onConfigurationChanged(c);
        if(owner!=null)owner.revokeControl();
    }
    @Override public void onDestroy(){
        unregisterReceiver(lock);
        if(owner!=null && owner.service==this)owner.stop("Se cerró la pantalla compartida.");
        super.onDestroy();
    }
}
