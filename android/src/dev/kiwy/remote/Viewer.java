package dev.kiwy.remote;

import android.widget.Toast;
import android.media.AudioAttributes;
import org.webrtc.audio.JavaAudioDeviceModule;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import org.json.*;
import org.webrtc.*;

final class Viewer implements Stage.Endpoint, PeerConnection.Observer, RendererCommon.RendererEvents {
    private final MainActivity app;
    private final Host host;
    private final String display;
    final SurfaceViewRenderer screen;
    private final EglBase egl;
    private final PeerConnectionFactory factory;
    private PeerConnection pc;
    private DataChannel input;
    private VideoTrack track;
    private AudioTrack sound;
    private boolean muted;
    private final MediaHealth health=new MediaHealth();
    private String audio="Esperando audio";
    private boolean lost,readyBefore;
    private static final java.util.concurrent.ExecutorService cleanup=
        java.util.concurrent.Executors.newSingleThreadExecutor();
    private final Runnable expired=this::lostConnection;
    private void lostConnection(){
        if(!closed && (lost || !rendered || (control && !ready())))
            app.retry(this,"La conexión no se recuperó.");
    }
    private final Runnable firstFrameTimeout=this::timedOut;
    private void timedOut(){
        if(!rendered && !closed)app.retry(this,"No se recibió video. Comprueba los permisos de pantalla y la red.");
    }
    private String session;
    private volatile boolean closed, rendered;
    private int sequence;
    final Stage stage;
    final boolean mac,control;
    final Quality quality;
    private final Quality.Size size;
    String resolution="Esperando video";

    Viewer(MainActivity app,Host host,String display,boolean mac,boolean control,Quality quality,int width,int height) {
        this.quality=quality;
        this.mac=mac;this.control=control;
        this.app=app; this.host=host; this.display=display;
        PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(app.getApplicationContext())
            .setEnableInternalTracer(false).createInitializationOptions());
        egl=EglBase.create();
        screen=new SurfaceViewRenderer(app);
        screen.init(egl.getEglBaseContext(),this);
        screen.setScalingType(RendererCommon.ScalingType.SCALE_ASPECT_FIT);
        screen.setKeepScreenOn(true);
        stage=new Stage(app,this,screen);
        DisplayDecoder decoder=new DisplayDecoder(egl.getEglBaseContext(),quality,width,height);
        size=decoder.size;
        JavaAudioDeviceModule module=JavaAudioDeviceModule.builder(app)
            .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
            .setUseStereoOutput(true).createAudioDeviceModule();
        try{
            factory=PeerConnectionFactory.builder().setAudioDeviceModule(module)
                .setVideoDecoderFactory(decoder).createPeerConnectionFactory();
        }finally{module.release();}
    }

    void start(){
        PeerConnection.RTCConfiguration config=new PeerConnection.RTCConfiguration(Collections.emptyList());
        config.sdpSemantics=PeerConnection.SdpSemantics.UNIFIED_PLAN;
        pc=factory.createPeerConnection(config,this);
        if(pc==null){fail("No se pudo iniciar WebRTC.");return;}
        input=pc.createDataChannel("input",new DataChannel.Init());
        if(input==null){fail("No se pudo iniciar el control remoto.");return;}
        input.registerObserver(new DataChannel.Observer(){
            public void onBufferedAmountChange(long previous){}
            public void onStateChange(){ui(Viewer.this::updateState);}
            public void onMessage(DataChannel.Buffer buffer){
                if(buffer.binary || buffer.data.remaining()>4096)return;
                byte[] bytes=new byte[buffer.data.remaining()];
                buffer.data.get(bytes);
                try{
                    JSONObject reply=new JSONObject(new String(bytes,StandardCharsets.UTF_8));
                    if("clipboard-file".equals(reply.optString("type"))){
                        IncomingFile file=new IncomingFile(reply.getString("token"),reply.getString("name"),reply.getLong("size"));
                        ui(()->app.incoming(file));
                    }
                    if("sas-result".equals(reply.optString("type")))ui(()->{
                        if(!awaitingSas)return;
                        awaitingSas=false;
                        stage.removeCallbacks(sasTimeout);
                        feedback(reply.optBoolean("ok")?"Solicitud recibida por Windows.":"El servicio de Windows no aceptó Ctrl + Alt + Supr.");
                    });
                }catch(JSONException|IllegalArgumentException ignored){}
            }
        });
        pc.addTransceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO,
            new RtpTransceiver.RtpTransceiverInit(RtpTransceiver.RtpTransceiverDirection.RECV_ONLY));
        pc.setAudioRecording(false);
        pc.addTransceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_AUDIO,
            new RtpTransceiver.RtpTransceiverInit(RtpTransceiver.RtpTransceiverDirection.RECV_ONLY));
        pc.createOffer(new SDP(){
            public void onCreateSuccess(SessionDescription offer){
                ui(()->pc.setLocalDescription(new SDP(){
                    public void onSetSuccess(){ ui(()->negotiate(offer.description)); }
                },offer));
            }
        },new MediaConstraints());
        screen.postDelayed(firstFrameTimeout,24000);
    }

    private void negotiate(String sdp){
        app.io.execute(()->{
            try{
                if(closed)return;
                JSONObject answer=host.post("/api/offer",new JSONObject().put("sdp",sdp).put("fps",Quality.FPS)
                    .put("displayID",display).put("codec","H264").put("audio",true).put("showCursor",false)
                    .put("maxWidth",size.width).put("maxHeight",size.height).put("maxBitrateMbps",quality.mbps));
                String id=answer.getString("sessionID");
                app.runOnUiThread(()->{
                    if(closed){releaseSession(id);return;}
                    app.status("Conectado. Esperando video…");
                    session=id;
                    pc.setRemoteDescription(new SDP(){},new SessionDescription(SessionDescription.Type.ANSWER,answer.optString("sdp")));
                });
            }catch(Exception e){fail("No se pudo negociar el video. "+app.message(e));}
        });
    }

    private void ui(Runnable fn){app.runOnUiThread(()->{if(!closed)fn.run();});}
    private void fail(String reason){ui(()->app.end(reason));}
    private void releaseSession(String id){
        // Never enqueue a late offer on a destroyed Activity's executor. When
        // switching displays, serialize teardown before the replacement offer.
        Runnable release=()->{try{host.disconnect(id);}catch(Exception ignored){}};
        try{app.io.execute(release);}
        catch(java.util.concurrent.RejectedExecutionException destroyed){cleanup.execute(release);}
    }
    void close(){
        if(closed)return;
        stage.removeCallbacks(expired);screen.removeCallbacks(firstFrameTimeout);
        stage.stop();
        closed=true;
        if(session!=null)releaseSession(session);
        if(track!=null)track.removeSink(screen);
        stage.removeCallbacks(sasTimeout);stage.removeCallbacks(audioStats);
        if(input!=null){
            input.unregisterObserver();
            input.dispose();
        }
        if(pc!=null)pc.dispose();
        screen.release();factory.dispose();egl.release();
    }

    private void send(ByteBuffer data){
        if(ready()){
            data.flip();input.send(new DataChannel.Buffer(data,true));
        }
    }
    private ByteBuffer packet(int size,int type,int mods){
        return ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN).put((byte)type).put((byte)mods);
    }
    private static short unit(float n){return (short)Math.round(65535*n);}
    public void pointer(int type,int button,float x,float y){
        ByteBuffer data=packet(type==1?10:11,type,0);
        if(type!=1)data.put((byte)button);
        send(data.putShort(unit(x)).putShort(unit(y)).putInt(++sequence));
    }
    public void wheel(float dx,float dy,float x,float y){
        send(packet(15,4,0).put((byte)3).putShort(unit(x)).putShort(unit(y)).putFloat(dx).putFloat(dy));
    }
    public void text(String value){
        if(!ready())return;
        for(int start=0;start<value.length();){
            int end=Math.min(value.length(),start+512);
            if(end<value.length() && Character.isHighSurrogate(value.charAt(end-1)))end--;
            String json="{\"type\":\"text\",\"text\":"+JSONObject.quote(value.substring(start,end))+"}";
            input.send(new DataChannel.Buffer(ByteBuffer.wrap(json.getBytes(StandardCharsets.UTF_8)),false));
            start=end;
        }
    }
    private boolean awaitingSas;
    private final Runnable sasTimeout=()->{
        awaitingSas=false;
        feedback("Windows no confirmó Ctrl + Alt + Supr.");
    };
    private void feedback(String value){Toast.makeText(app,value,Toast.LENGTH_SHORT).show();}
    private boolean ready(){return rendered && control && !lost && !closed && input!=null && input.state()==DataChannel.State.OPEN;}
    void unlockKeyboard(boolean enabled){
        if(!mac || closed)return;
        if(!enabled || !control){
            new android.app.AlertDialog.Builder(app).setTitle("Configura tu Mac")
                .setMessage("En la Mac abre Kiwy Remote → Ajustes y activa Desbloqueo remoto. En Compartir esta Mac revisa los permisos. Después vuelve a conectar.")
                .setPositiveButton("Entendido",null).show();
            return;
        }
        if(!ready() || !rendered){feedback("Espera a que aparezca el escritorio.");return;}
        new android.app.AlertDialog.Builder(app).setTitle("Desbloquear Mac")
            .setMessage("Confirma que ves la pantalla de bloqueo de tu Mac y que el campo de contraseña está seleccionado. Escribe tu contraseña con el teclado y pulsa Intro. Kiwy Remote no la guarda.")
            .setNegativeButton("Cancelar",null)
            .setPositiveButton("Abrir teclado",(dialog,which)->stage.post(()->{
                if(ready() && rendered && stage.isAttachedToWindow())stage.passwordKeyboard();
            })).show();
    }
    void shortcut(Shortcut shortcut){
        if(!ready()){feedback("El control remoto todavía no está conectado.");return;}
        if(!shortcut.secure){key(shortcut.code,shortcut.mods);return;}
        if(mac || awaitingSas)return;
        ByteBuffer message=ByteBuffer.wrap(Shortcut.SAS_MESSAGE.getBytes(StandardCharsets.UTF_8));
        awaitingSas=true;
        if(input.send(new DataChannel.Buffer(message,false)))stage.postDelayed(sasTimeout,4000);
        else {awaitingSas=false;feedback("No se pudo enviar Ctrl + Alt + Supr.");}
    }
    public void key(String code,int mods){
        if(!ready())return;
        boolean sent=true;
        for(ByteBuffer data:Shortcut.chord(code,mods)){
            // Attempt every release even if a previous send failed.
            sent &= input.send(new DataChannel.Buffer(data,true));
        }
        if(!sent)feedback("La conexión se interrumpió al enviar las teclas.");
    }
    abstract class SDP implements SdpObserver {
        public void onCreateFailure(String error){fail("Error al crear la sesión de video.");}
        public void onSetFailure(String error){fail("Formato de video incompatible.");}
        public void onCreateSuccess(SessionDescription s){}
        public void onSetSuccess(){}
    }
    void resumeChecks(){
        if(lost || (rendered && control && !ready()))updateState();
    }
    private void updateState(){
        if(closed)return;
        stage.removeCallbacks(expired);
        if(lost || (rendered && control && !ready())){
            app.status(lost?"Reconectando…":"Solo video · Esperando control…");
            stage.postDelayed(expired,8000);
        }else if(rendered){
            if(!readyBefore){readyBefore=true;stage.requestFocus();}
            app.videoReady(control);
        }
    }
    public void onFirstFrameRendered(){ui(()->{
        rendered=true;
        if(sound==null)audio="El anfitrión no ha compartido audio";
        stage.removeCallbacks(audioStats);stage.post(audioStats);
        updateState();
    });}
    String audioStatus(){return muted?"Silenciado":audio;}
    void reader(){
        String target=mac?"VoiceOver (⌘ + F5)":"Narrador (Ctrl + Windows + Intro)";
        new android.app.AlertDialog.Builder(app).setTitle("Lector del anfitrión")
            .setMessage("Esto alterna "+target+" también en la computadora. Pide permiso a quien la use. Para oír su voz necesitas audio compartido y activo. Kiwy no recibe el árbol de accesibilidad remoto.")
            .setNegativeButton("Cancelar",null)
            .setPositiveButton("Alternar lector",(d,w)->{
                if(!ready()){feedback("Espera a que el control esté disponible.");return;}
                if(muted)toggleAudio();
                key(mac?"F5":"Enter",mac?Shortcut.META:Shortcut.META|Shortcut.CTRL);
            }).show();
    }
    public void onFrameResolutionChanged(int width,int height,int rotation){
        ui(()->{
            int w=rotation%180==0?width:height,h=rotation%180==0?height:width;
            resolution=w+" × "+h;
            stage.videoSize(w,h);
        });
    }
    private final Runnable audioStats=new Runnable(){
        public void run(){
            if(closed || pc==null)return;
            pc.getStats(report->{
                for(RTCStats stat:report.getStatsMap().values()){
                    java.util.Map<String,Object> fields=stat.getMembers();
                    if(!"inbound-rtp".equals(stat.getType()))continue;
                    Object packets=fields.get("packetsReceived"),energy=fields.get("totalAudioEnergy");
                    if("audio".equals(fields.get("kind")))ui(()->{
                        if(sound==null)return;
                        long count=packets instanceof Number?((Number)packets).longValue():0;
                        audio=health.audio(count,energy instanceof Number?((Number)energy).doubleValue():null);
                        app.updateSound();
                    });
                    if("video".equals(fields.get("kind")) && packets instanceof Number && fields.get("framesDecoded") instanceof Number){
                        long count=((Number)packets).longValue(),frames=((Number)fields.get("framesDecoded")).longValue();
                        ui(()->{if(rendered && !lost && health.stalled(count,frames))
                            app.retry(Viewer.this,"Se recibe video pero no se pudo actualizar la imagen.");});
                    }
                }
            });
            stage.postDelayed(this,4000);
        }
    };
    boolean muted(){return muted;}
    boolean toggleAudio(){
        muted=!muted;
        if(sound!=null)sound.setEnabled(!muted);
        pc.setAudioPlayout(!muted);
        app.updateSound();return muted;
    }
    public void onAddTrack(RtpReceiver receiver,MediaStream[] streams){
        MediaStreamTrack media=receiver.track();
        if(media instanceof AudioTrack)ui(()->{
            sound=(AudioTrack)media;sound.setEnabled(!muted);
            stage.removeCallbacks(audioStats);stage.post(audioStats);
        });
        if(media instanceof VideoTrack)ui(()->{
            if(track!=null)track.removeSink(screen);
            track=(VideoTrack)media;track.addSink(screen);
        });
    }
    public void onIceConnectionChange(PeerConnection.IceConnectionState s){
        ui(()->{
            if(s==PeerConnection.IceConnectionState.FAILED){lost=true;app.retry(this,"Se perdió la conexión de video.");}
            else if(s==PeerConnection.IceConnectionState.DISCONNECTED){
                lost=true;stage.stop();updateState();
            }else if(s==PeerConnection.IceConnectionState.CONNECTED || s==PeerConnection.IceConnectionState.COMPLETED){
                lost=false;updateState();
            }
        });
    }
    public void onSignalingChange(PeerConnection.SignalingState s){}
    public void onIceConnectionReceivingChange(boolean b){}
    public void onIceGatheringChange(PeerConnection.IceGatheringState s){}
    public void onIceCandidate(IceCandidate c){}
    public void onIceCandidatesRemoved(IceCandidate[] c){}
    public void onAddStream(MediaStream s){}
    public void onRemoveStream(MediaStream s){}
    public void onDataChannel(DataChannel d){}
    public void onRenegotiationNeeded(){}
}
