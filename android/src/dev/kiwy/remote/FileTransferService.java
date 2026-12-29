package dev.kiwy.remote;

import android.app.*;
import android.content.*;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import java.lang.ref.WeakReference;

/**
 * Keep the user-initiated data link foregrounded while another activity owns the
 * document picker and until this single transfer ends. All calls run on main.
 * No socket, URI, file name or connection credential is put in an intent.
 */
public final class FileTransferService extends Service {
    private static final String CHANNEL="kiwy.transfers",STOP="stop",ID="generation";
    private static final int NOTIFICATION=735;
    private static WeakReference<DirectActivity> owner=new WeakReference<>(null);
    private static int generation;
    private static FileTransferService service;
    private int running;
    private long updated;

    static boolean begin(DirectActivity activity){
        if(owner.get()!=null)return false;
        owner=new WeakReference<>(activity);
        try{
            activity.startForegroundService(new Intent(activity,FileTransferService.class).putExtra(ID,++generation));
            return true;
        }catch(RuntimeException denied){owner.clear();return false;}
    }
    static void release(DirectActivity activity){
        if(owner.get()!=activity)return;
        owner.clear();
        FileTransferService current=service;
        if(current!=null && current.running==generation){
            current.running=0;
            current.stopForeground(STOP_FOREGROUND_REMOVE);
            current.stopSelf();
        }
    }
    static void update(DirectActivity activity,boolean sending,int percent){
        FileTransferService s=service;
        if(s==null || owner.get()!=activity || s.running!=generation)return;
        long now=android.os.SystemClock.elapsedRealtime();
        if(percent>0 && percent<100 && now-s.updated<1000)return;
        s.updated=now;
        String label=percent==100?"Comprobando integridad":sending?"Enviando archivo":"Recibiendo archivo";
        try{s.getSystemService(NotificationManager.class).notify(NOTIFICATION,s.notification(label,percent));}
        catch(RuntimeException ignored){}
    }
    @Override public IBinder onBind(Intent intent){return null;}
    @Override public void onCreate(){
        super.onCreate();service=this;
        NotificationChannel channel=new NotificationChannel(CHANNEL,"Transferencia de archivos",NotificationManager.IMPORTANCE_LOW);
        channel.setDescription("Mantiene la conexión durante la selección y el envío de un archivo.");
        getSystemService(NotificationManager.class).createNotificationChannel(channel);
    }
    private Notification notification(String text,int percent){
        PendingIntent stop=PendingIntent.getService(this,running,new Intent(this,FileTransferService.class)
            .setAction(STOP).putExtra(ID,running),PendingIntent.FLAG_IMMUTABLE);
        Notification.Builder b=new Notification.Builder(this,CHANNEL).setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentTitle("Kiwy · Transferencia").setContentText(text).setOngoing(true).setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS).setVisibility(Notification.VISIBILITY_PRIVATE)
            .setProgress(100,Math.max(0,percent),percent<0)
            .addAction(new Notification.Action.Builder(null,"Detener",stop).build());
        if(Build.VERSION.SDK_INT>=31)b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
        return b.build();
    }
    @Override public int onStartCommand(Intent intent,int flags,int startId){
        DirectActivity activity=owner.get();
        if(activity==null || intent==null){stopSelf(startId);return START_NOT_STICKY;}
        if(intent.getIntExtra(ID,-1)!=generation)return START_NOT_STICKY;
        if(STOP.equals(intent.getAction())){
            activity.stopFile("Transferencia detenida.");
            return START_NOT_STICKY;
        }
        running=generation;
        try{
            Notification n=notification("Esperando la selección del archivo…",-1);
            if(Build.VERSION.SDK_INT>=29)startForeground(NOTIFICATION,n,ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
            else startForeground(NOTIFICATION,n);
        }catch(RuntimeException denied){
            activity.stopFile("Android no permitió iniciar la transferencia. Abre Kiwy y vuelve a intentarlo.");
            stopSelf(startId);return START_NOT_STICKY;
        }
        // Starting the picker before promotion can put Kiwy in the background too early.
        activity.openDocumentPicker();
        return START_NOT_STICKY;
    }
    @Override public void onTimeout(int startId,int type){
        DirectActivity activity=owner.get();
        if(activity!=null && running==generation)activity.stopFile("Android agotó el tiempo de transferencia en segundo plano. Vuelve a Kiwy para reintentarlo.");
        stopSelf();
    }
    @Override public void onDestroy(){
        if(service==this)service=null;
        DirectActivity activity=owner.get();
        if(running==generation && activity!=null)activity.stopFile("Android interrumpió la transferencia.");
        super.onDestroy();
    }
}
