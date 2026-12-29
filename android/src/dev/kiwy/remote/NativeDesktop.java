package dev.kiwy.remote;

import android.app.AlertDialog;
import android.graphics.*;
import android.text.InputType;
import android.view.*;
import android.widget.*;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/** The Windows sign-in session is independent of the WebRTC screen share. */
final class NativeDesktop extends FrameLayout implements Stage.Endpoint {
    private static native int start(String ip,String pin,String user,byte[] secret);
    private static native int frame(int id,ByteBuffer pixels);
    private static native void send(int id,int kind,int a,int b);
    private static native void stop(int id);

    static void prompt(MainActivity app,String ip,String pin,String name){
        try{System.loadLibrary("kiwy_desktop");}
        catch(UnsatisfiedLinkError e){app.status("El motor de Windows no está disponible en esta instalación.");return;}
        LinearLayout column=app.stack(false);
        int pad=app.dp(20);
        column.setPadding(pad,pad,pad,0);
        column.setImportantForAutofill(IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        TextView target=new TextView(app);
        target.setText(name+"\nCódigo de la PC   "+pin.substring(0,12)+"\n\nCompara el código en Ajustes de Kiwy en la PC. Requiere una edición compatible con Escritorio remoto, NLA y Kiwy activo. Entrar puede bloquear la pantalla local y reemplazará la asistencia. Sin audio en este modo.");
        column.addView(target);
        EditText user=new EditText(app),password=new EditText(app);
        user.setSingleLine();user.setHint("Usuario de Windows");column.addView(user);
        password.setSingleLine();password.setHint("Contraseña de Windows, no el PIN");
        password.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD);
        password.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        column.addView(password);
        ScrollView scroll=new ScrollView(app);scroll.addView(column);
        AlertDialog dialog=new AlertDialog.Builder(app).setTitle("Entrar a Windows").setView(scroll)
            .setNegativeButton("Cancelar",null).setPositiveButton("Entrar",null).create();
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        dialog.setOnDismissListener(d->password.getText().clear());
        int request=app.currentRequest();
        dialog.show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{
            if(!app.validRequest(request)){dialog.dismiss();return;}
            String account=user.getText().toString().trim();
            if(account.isEmpty()){user.setError("Escribe tu usuario");return;}
            if(password.length()==0){password.setError("Escribe tu contraseña");return;}
            ByteBuffer encoded=StandardCharsets.UTF_8.encode(java.nio.CharBuffer.wrap(password.getText()));
            byte[] secret=new byte[encoded.remaining()];encoded.get(secret);
            if(encoded.hasArray())Arrays.fill(encoded.array(),(byte)0);
            int session;
            try{session=start(ip,pin,account,secret);}
            finally{Arrays.fill(secret,(byte)0);password.getText().clear();}
            dialog.dismiss();
            if(session<=0){app.status("Verifica la dirección de Tailscale y la identidad de Windows.");return;}
            app.showWindows(new NativeDesktop(app,session));
        });
    }

    private final int id;
    private final MainActivity app;
    private final ImageView display;
    private final ByteBuffer pixels=ByteBuffer.allocateDirect(2560*1600*4);
    private Bitmap bitmap;
    final Stage stage;
    final TextView label;
    private boolean closed;
    private final Runnable refresh=new Runnable(){
        public void run(){
            if(closed)return;
            pixels.clear();
            int size=frame(id,pixels);
            if(size<0){
                app.exitWindows(size==-1?"Comprueba Escritorio remoto, NLA y la red de Tailscale.":
                    size==-2?"No se pudo verificar el certificado de la PC. Revisa Ajustes y vuelve a compartir.":
                    size==-3?"Windows no completó el inicio. Comprueba usuario, contraseña y permiso de acceso remoto.":
                    "Terminó la sesión de Windows.");return;
            }
            if(size>0){
                int w=size>>>16,h=size&65535;
                if(bitmap==null || bitmap.getWidth()!=w || bitmap.getHeight()!=h){
                    bitmap=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);
                    bitmap.setHasAlpha(false);display.setImageBitmap(bitmap);
                    stage.videoSize(w,h);label.setVisibility(GONE);
                }
                bitmap.copyPixelsFromBuffer(pixels);display.invalidate();
            }
            postDelayed(this,32);
        }
    };
    NativeDesktop(MainActivity a,int session){
        super(a);app=a;id=session;
        setKeepScreenOn(true);setBackgroundColor(0xff101114);
        display=new ImageView(a);display.setScaleType(ImageView.ScaleType.FIT_XY);
        stage=new Stage(a,this,display);
        addView(stage,-1,-1);
        label=a.text("Conectando a Windows…",14,Color.WHITE,true);
        label.setAccessibilityLiveRegion(ACCESSIBILITY_LIVE_REGION_POLITE);
        addView(label,new LayoutParams(-2,-2,Gravity.CENTER));
        Button tab=a.button("›",false,()->controls());tab.setPadding(0,0,0,0);
        tab.setContentDescription("Controles de Windows y desconexión");
        addView(tab,new LayoutParams(a.dp(48),a.dp(56),Gravity.LEFT|Gravity.CENTER_VERTICAL));
        stage.requestFocus();post(refresh);
    }
    void close(){closed=true;removeCallbacks(refresh);stage.stop();stop(id);display.setImageBitmap(null);bitmap=null;}
    private void controls(){
        if(closed)return;
        String[] list={stage.keyboard?"Ocultar teclado":"Teclado","Intro","Ctrl + C","Ctrl + V","Ctrl + Alt + Fin","Pasar datos","Puntero y zoom","Tab","Esc","Desconectar sin cerrar sesión"};
        new AlertDialog.Builder(app).setTitle("Windows · Sin audio").setItems(list,(d,i)->{
            if(closed)return;
            switch(i){
                case 0:post(()->stage.toggleKeyboard());break;
                case 1:key("Enter",0);break;
                case 2:chord(29,46);break;
                case 3:chord(29,47);break;
                case 4:chord(29,56,0xe053);break;
                case 5:app.transferMenu();break;
                case 6:stage.showControls();break;
                case 7:key("Tab",0);break;
                case 8:key("Escape",0);break;
                case 9:app.exitWindows("RDP desconectado. No se cerró la sesión de Windows.");break;
            }
        }).show();
    }
    private void chord(int... keys){
        for(int k:keys)send(id,5,k,0);
        for(int j=keys.length-1;j>=0;j--)send(id,6,keys[j],0);
    }
    public void pointer(int type,int button,float x,float y){
        send(id,1,Math.round(x*65535),Math.round(y*65535));
        if(type!=1)send(id,type,button,0);
    }
    public void wheel(float x,float y,float px,float py){if(y!=0)send(id,4,Math.round(-y*3),0);if(x!=0)send(id,8,Math.round(x*3),0);}
    public void text(String text){text.codePoints().forEach(c->{if(c==10)key("Enter",0);else send(id,7,c,0);});}
    public void key(String code,int mods){
        chord(RemoteKey.chord(code,mods));
    }
}
