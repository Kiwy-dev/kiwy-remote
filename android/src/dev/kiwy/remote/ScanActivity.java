package dev.kiwy.remote;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.ImageFormat;
import android.graphics.SurfaceTexture;
import android.hardware.Camera;
import android.os.Bundle;
import android.os.Handler;
import android.view.*;
import android.widget.*;
import com.google.zxing.*;
import com.google.zxing.common.HybridBinarizer;
import com.google.zxing.qrcode.QRCodeReader;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** On-demand, offline QR reader. Only a normalized Kiwy URL leaves the scanner. */
@SuppressWarnings("deprecation")
public final class ScanActivity extends Activity implements TextureView.SurfaceTextureListener {
    private final ExecutorService decoder=Executors.newSingleThreadExecutor();
    private final Handler handler=new Handler(android.os.Looper.getMainLooper());
    private TextureView preview;
    private TextView hint;
    private Camera camera;
    private boolean resumed;
    private int width,height;
    private int dp(int n){return Math.round(n*getResources().getDisplayMetrics().density);}
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        LinearLayout root=new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);root.setBackgroundColor(0xff0d262f);
        root.setGravity(Gravity.CENTER);setContentView(root);
        root.setOnApplyWindowInsetsListener((v,i)->{
            v.setPadding(i.getSystemWindowInsetLeft(),i.getSystemWindowInsetTop(),i.getSystemWindowInsetRight(),i.getSystemWindowInsetBottom());
            return i;
        });
        hint=new TextView(this);hint.setText("Apunta al QR de Kiwy Remote en tu computadora");
        hint.setTextSize(18);hint.setTextColor(0xffffffff);hint.setGravity(Gravity.CENTER);
        hint.setPadding(dp(22),dp(18),dp(22),dp(18));root.addView(hint,-1,-2);
        FrameLayout holder=new FrameLayout(this);root.addView(holder,new LinearLayout.LayoutParams(-1,0,1));
        preview=new TextureView(this);preview.setSurfaceTextureListener(this);
        holder.addView(preview,new FrameLayout.LayoutParams(-1,-1,Gravity.CENTER));
        Button cancel=new Button(this);cancel.setText("Cancelar");cancel.setAllCaps(false);
        cancel.setOnClickListener(v->finish());root.addView(cancel,-1,dp(60));
        if(checkSelfPermission(Manifest.permission.CAMERA)!=PackageManager.PERMISSION_GRANTED)
            requestPermissions(new String[]{Manifest.permission.CAMERA},1);
    }
    @Override public void onRequestPermissionsResult(int request,String[] permissions,int[] results){
        super.onRequestPermissionsResult(request,permissions,results);
        if(results.length==0 || results[0]!=PackageManager.PERMISSION_GRANTED){
            Toast.makeText(this,"También puedes pegar el enlace privado del equipo.",Toast.LENGTH_LONG).show();
            finish();
        }else start();
    }
    @Override protected void onResume(){super.onResume();resumed=true;start();}
    @Override protected void onPause(){resumed=false;stop();super.onPause();}
    @Override protected void onDestroy(){decoder.shutdownNow();super.onDestroy();}
    public void onSurfaceTextureAvailable(SurfaceTexture s,int w,int h){start();}
    public boolean onSurfaceTextureDestroyed(SurfaceTexture s){stop();return true;}
    public void onSurfaceTextureUpdated(SurfaceTexture s){}
    public void onSurfaceTextureSizeChanged(SurfaceTexture s,int w,int h){}
    private void stop(){
        handler.removeCallbacksAndMessages(null);
        if(camera!=null){camera.release();camera=null;}
    }
    private void start(){
        if(camera!=null || !resumed || !preview.isAvailable() || isFinishing() ||
            checkSelfPermission(Manifest.permission.CAMERA)!=PackageManager.PERMISSION_GRANTED)return;
        try{
            Camera.CameraInfo info=new Camera.CameraInfo();
            int id=0;
            for(;id<Camera.getNumberOfCameras();id++){
                Camera.getCameraInfo(id,info);
                if(info.facing==Camera.CameraInfo.CAMERA_FACING_BACK)break;
            }
            camera=Camera.open(id);
            Camera.Parameters p=camera.getParameters();
            Camera.Size best=null;
            for(Camera.Size size:p.getSupportedPreviewSizes()){
                if(best==null || Math.abs(size.width-1280)<Math.abs(best.width-1280))best=size;
            }
            width=best.width;height=best.height;
            p.setPreviewSize(width,height);p.setPreviewFormat(ImageFormat.NV21);
            if(p.getSupportedFocusModes().contains(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE))
                p.setFocusMode(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE);
            camera.setParameters(p);
            camera.setDisplayOrientation(info.orientation);
            int w=info.orientation%180==0?width:height,h=info.orientation%180==0?height:width;
            View container=(View)preview.getParent();
            float scale=Math.min((float)container.getWidth()/w,(float)container.getHeight()/h);
            preview.setLayoutParams(new FrameLayout.LayoutParams(Math.round(scale*w),Math.round(scale*h),Gravity.CENTER));
            camera.setPreviewTexture(preview.getSurfaceTexture());
            camera.startPreview();next();
        }catch(Exception ex){
            stop();hint.setText("No se pudo abrir la cámara. Puedes volver y pegar el enlace privado.");
        }
    }
    private void next(){
        if(camera==null)return;
        camera.setOneShotPreviewCallback((bytes,source)->{
            if(source!=camera || bytes==null || decoder.isShutdown())return;
            int w=width,h=height;
            decoder.execute(()->{
                String candidate=null;
                try{
                    PlanarYUVLuminanceSource y=new PlanarYUVLuminanceSource(bytes,w,h,0,0,w,h,false);
                    String raw=new QRCodeReader().decode(new BinaryBitmap(new HybridBinarizer(y))).getText();
                    candidate=Address.fromQR(raw);
                }catch(ReaderException ignored){}catch(IllegalArgumentException invalid){candidate="";}
                final String link=candidate;
                handler.post(()->{
                    if(source!=camera || !resumed)return;
                    if(link!=null && !link.isEmpty()){
                        hint.setText("QR leído. Verificando equipo…");
                        stop();setResult(RESULT_OK,new Intent().putExtra("host",link));finish();return;
                    }
                    if(link!=null)hint.setText("Usa el QR privado de Tailscale que muestra Kiwy Remote.");
                    handler.postDelayed(this::next,130);
                });
            });
        });
    }
}
