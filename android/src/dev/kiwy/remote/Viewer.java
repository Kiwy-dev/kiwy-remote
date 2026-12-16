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
    long receivedAudioPackets;
    boolean audioSignal;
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
        input.registerObserver(new DataChannel.Observer(){
            public void onBufferedAmountChange(long previous){}
            public void onStateChange(){}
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
        screen.postDelayed(()->{if(!rendered && !closed)fail("No se recibió video. Comprueba los permisos de la pantalla y la conexión UDP en Tailscale.");},24000);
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
                    session=id;
                    pc.setRemoteDescription(new SDP(){},new SessionDescription(SessionDescription.Type.ANSWER,answer.optString("sdp")));
                });
            }catch(Exception e){fail("No se pudo negociar el video. "+app.message(e));}
        });
    }

    private void ui(Runnable fn){app.runOnUiThread(()->{if(!closed)fn.run();});}
    private void fail(String reason){ui(()->app.end(reason));}
    private void releaseSession(String id){app.io.execute(()->{try{host.disconnect(id);}catch(Exception ignored){}});}
    void close(){
        if(closed)return;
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
        if(!closed && input!=null && input.state()==DataChannel.State.OPEN){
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
        if(closed || input==null || input.state()!=DataChannel.State.OPEN)return;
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
    private boolean ready(){return !closed && input!=null && input.state()==DataChannel.State.OPEN;}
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
    public void onFirstFrameRendered(){rendered=true;ui(()->app.videoReady(control));}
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
                    if(!"inbound-rtp".equals(stat.getType()) || !"audio".equals(fields.get("kind")))continue;
                    Object packets=fields.get("packetsReceived"),energy=fields.get("totalAudioEnergy");
                    ui(()->{
                        if(packets instanceof Number)receivedAudioPackets=((Number)packets).longValue();
                        if(energy instanceof Number && ((Number)energy).doubleValue()>0)audioSignal=true;
                    });
                }
            });
            stage.postDelayed(this,4000);
        }
    };
    boolean toggleAudio(){
        muted=!muted;
        if(sound!=null)sound.setEnabled(!muted);
        pc.setAudioPlayout(!muted);
        return muted;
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
        if(s==PeerConnection.IceConnectionState.FAILED)fail("Se perdió la conexión de video.");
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
