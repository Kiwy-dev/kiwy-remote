package dev.kiwy.remote;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.GestureDescription;
import android.app.KeyguardManager;
import android.graphics.Path;
import android.os.PowerManager;
import android.os.SystemClock;
import android.view.accessibility.AccessibilityEvent;
import java.lang.ref.WeakReference;

/** No view tree, keystroke logging, global actions or clipboard access. */
public final class AttendedGestures extends AccessibilityService {
    private static AttendedGestures service;
    private static volatile WeakReference<DirectActivity> fileUiOwner=new WeakReference<>(null);
    private static volatile boolean fileUiBlocked;
    private String foreground="";
    private long last;
    private final TouchCommand.Decoder decoder=new TouchCommand.Decoder();
    @Override protected void onServiceConnected(){service=this;}
    @Override public void onAccessibilityEvent(AccessibilityEvent event){
        if(event.getEventType()!=AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED)return;
        if(ShareSession.current==null || !ShareSession.current.control){
            foreground="";decoder.reset();return;
        }
        // Keep only the current package name locally to avoid touching system dialogs.
        foreground=event.getPackageName()==null?"":event.getPackageName().toString();
        decoder.reset();
    }
    @Override public void onInterrupt(){lost();}
    @Override public void onDestroy(){lost();super.onDestroy();}
    private void lost(){
        if(service==this){
            service=null;
            if(ShareSession.current!=null)ShareSession.current.revokeControl();
        }
        decoder.reset();foreground="";
    }
    static boolean available(){return service!=null;}
    static void release(){if(service!=null)service.decoder.reset();}
    static void fileUi(DirectActivity owner,boolean blocked){
        if(blocked){
            if(owner==null)return;
            fileUiOwner=new WeakReference<>(owner);
            fileUiBlocked=true;
            release();
        }else{
            DirectActivity current=fileUiOwner.get();
            if(owner==null || current==null || owner==current){
                fileUiBlocked=false;
                fileUiOwner=new WeakReference<>(null);
            }
        }
    }
    static void end(){if(service!=null){service.foreground="";service.decoder.reset();}}
    static void apply(ShareSession source,byte[] packet,int width,int height){
        AttendedGestures s=service;
        if(s==null || fileUiBlocked || source!=ShareSession.current || !source.control || !source.connected || !source.sharing)return;
        if(s.decoder.canSkip(packet,SystemClock.elapsedRealtime()-s.last<TouchCommand.MIN_INTERVAL_MS))return;
        String app=s.foreground;
        // Both installed editions can grant access. Neither may accept a remote gesture.
        if(app.isEmpty() || app.equals(s.getPackageName()) || app.equals("dev.kiwy.remote") ||
            app.equals("dev.kiwy.remote.trial") || app.equals("android") ||
            app.startsWith("com.android.systemui") || app.contains("permissioncontroller") ||
            app.contains("packageinstaller") || app.contains(".settings") ||
            app.contains(".documentsui") || app.contains(".intentresolver") ||
            s.getSystemService(KeyguardManager.class).isDeviceLocked() ||
            !s.getSystemService(PowerManager.class).isInteractive()){s.decoder.reset();return;}
        long now=SystemClock.elapsedRealtime();
        TouchCommand g=s.decoder.read(packet,now);
        if(g==null || now-s.last<TouchCommand.MIN_INTERVAL_MS)return;
        // Exclude notification shade and navigation edges, including the full swipe path.
        if(Math.min(g.fromY,g.toY)<0.065f || Math.max(g.fromY,g.toY)>0.935f ||
           Math.min(g.fromX,g.toX)<0.025f || Math.max(g.fromX,g.toX)>0.975f)return;
        Path path=new Path();path.moveTo(g.fromX*(width-1),g.fromY*(height-1));
        if(g.fromX!=g.toX || g.fromY!=g.toY)path.lineTo(g.toX*(width-1),g.toY*(height-1));
        GestureDescription gesture=new GestureDescription.Builder()
            .addStroke(new GestureDescription.StrokeDescription(path,0,g.millis)).build();
        s.last=now;s.dispatchGesture(gesture,null,null);
    }
}
