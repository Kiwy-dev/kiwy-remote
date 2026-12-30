package dev.kiwy.remote;

import android.app.Activity;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;
import org.json.JSONArray;
import org.json.JSONObject;
import org.webrtc.*;

/** One receive-only video. A separate channel requires explicit session permission. */
final class PairingViewer implements Stage.Endpoint, PeerConnection.Observer, RendererCommon.RendererEvents {
    private final Handler main=new Handler(Looper.getMainLooper());
    private final Consumer<String> status;
    private final Runnable ended;
    private final SurfaceViewRenderer screen;
    private final PairingPolicy.Permission gate=new PairingPolicy.Permission();
    final Stage stage;
    private final Consumer<Boolean> controls;
    private boolean previousAccess;
    private final boolean touchOnly;
    private int sequence;
    private DataChannel input;
    private EglBase egl;
    private PeerConnectionFactory factory;
    private PeerConnection pc;
    private VideoTrack video;
    private Consumer<String> answer;
    private boolean localSet,closed,rendered,direct;
    private final Runnable gatherTimeout=()->fail("No se completó la búsqueda de conexión en 15 segundos.");
    private final Runnable videoTimeout=()->fail("No se recibió video. Vuelve a vincular los equipos.");
    private final Runnable lostTimeout=()->fail("Se perdió la conexión de asistencia.");

    PairingViewer(Activity app,Consumer<String> status,Runnable ended,Consumer<Boolean> controls,boolean capable,boolean touchOnly){
        this.touchOnly=touchOnly;
        this.controls=controls;
        gate.advertised=capable;
        this.status=status;
        this.ended=ended;
        screen=new SurfaceViewRenderer(app);
        screen.setKeepScreenOn(true);
        screen.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        int cursor=app.getSharedPreferences("kiwy",Activity.MODE_PRIVATE).getInt("pointer.style",0);
        stage=new Stage(app,this,screen,cursor>=0 && cursor<PointerDesign.LABELS.length?cursor:0);stage.touchOnly=touchOnly;stage.control(false);
        try{
            PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(app.getApplicationContext())
                .setEnableInternalTracer(false).createInitializationOptions());
            egl=EglBase.create();
            screen.init(egl.getEglBaseContext(),this);
            screen.setScalingType(RendererCommon.ScalingType.SCALE_ASPECT_FIT);
            PeerConnectionFactory.Builder builder=PeerConnectionFactory.builder()
                .setVideoDecoderFactory(new DefaultVideoDecoderFactory(egl.getEglBaseContext()));
            String trials=VideoProfile.receiveFieldTrials();
            if(!trials.isEmpty())builder.setFieldTrials(trials);
            factory=builder.createPeerConnectionFactory();
        }catch(RuntimeException | LinkageError e){
            ui(()->fail("El motor de video no está disponible en este equipo."));
        }
    }
    View view(){return stage;}
    void metrics(Consumer<String> callback){
        if(closed || pc==null)return;
        pc.getStats(report->{
            java.util.Map<String,RTCStats> stats=report.getStatsMap();
            java.util.Map<String,Object> video=java.util.Collections.emptyMap();
            Object rtt=null;
            for(RTCStats stat:stats.values()){
                java.util.Map<String,Object> fields=stat.getMembers();
                if("inbound-rtp".equals(stat.getType()) && "video".equals(fields.get("kind")))video=fields;
                if("transport".equals(stat.getType()) && fields.get("selectedCandidatePairId") instanceof String){
                    RTCStats pair=stats.get(fields.get("selectedCandidatePairId"));
                    if(pair!=null)rtt=pair.getMembers().get("currentRoundTripTime");
                }
            }
            String text=VideoProfile.metrics(video,rtt);
            ui(()->callback.accept(text));
        });
    }
    boolean thumbnail(Consumer<android.graphics.Bitmap> receive){
        if(closed || !rendered || !gate.connected || video==null)return false;
        // One frame from the authorized remote texture only, never the screen or the camera.
        screen.addFrameListener(bitmap->ui(()->{
            if(bitmap!=null && gate.connected && rendered && video!=null)receive.accept(bitmap);
        }),0.125f);
        return true;
    }
    private void ui(Runnable work){main.post(()->{if(!closed)work.run();});}
    private void fail(String reason){
        if(closed)return;
        close();status.accept(reason);ended.run();
    }
    static List<PeerConnection.IceServer> servers(JSONArray entries){
        List<PeerConnection.IceServer> result=new ArrayList<>();
        if(entries==null)return result;
        if(entries.length()>16)throw new IllegalArgumentException();
        long now=System.currentTimeMillis()/1000;
        for(int i=0;i<entries.length();i++){
            JSONObject item=entries.optJSONObject(i);
            if(item==null)throw new IllegalArgumentException();
            String url=item.optString("url"),user=item.optString("username"),key=item.optString("credential");
            if(!PairingPolicy.valid(url,user,key,now))throw new IllegalArgumentException();
            PeerConnection.IceServer.Builder server=PeerConnection.IceServer.builder(url);
            if(!user.isEmpty())server.setUsername(user).setPassword(key);
            result.add(server.createIceServer());
        }
        return result;
    }
    void receiveDirect(String sdp,JSONArray ice,Consumer<String> sendAnswer){
        if(closed || pc!=null)return;
        direct=true;receive(sdp,ice,sendAnswer);
    }
    void receive(String sdp,JSONArray ice,Consumer<String> sendAnswer){
        if(closed || pc!=null)return;
        if(factory==null || !PairingPolicy.videoOffer(sdp)){fail("Se requiere una oferta de solo video.");return;}
        try{
            PeerConnection.RTCConfiguration config=new PeerConnection.RTCConfiguration(servers(ice));
            config.sdpSemantics=PeerConnection.SdpSemantics.UNIFIED_PLAN;
            pc=factory.createPeerConnection(config,this);
            if(pc==null){fail("No se pudo abrir la asistencia.");return;}
            pc.setAudioRecording(false);pc.setAudioPlayout(false);
            answer=sendAnswer;
            main.postDelayed(gatherTimeout,15000);
            status.accept("Buscando conexión de video…");
            pc.setRemoteDescription(new SDP(){
                public void onSetSuccess(){ui(PairingViewer.this::createAnswer);}
            },new SessionDescription(SessionDescription.Type.OFFER,sdp));
        }catch(RuntimeException invalid){fail("La invitación ha caducado o no es compatible.");}
    }
    private void createAnswer(){
        List<RtpTransceiver> media=pc.getTransceivers();
        if(media.size()!=1 || media.get(0).getMediaType()!=MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO ||
           !media.get(0).setDirection(RtpTransceiver.RtpTransceiverDirection.RECV_ONLY)){
            fail("La asistencia debe compartir una sola pantalla.");return;
        }
        pc.createAnswer(new SDP(){
            public void onCreateSuccess(SessionDescription description){
                ui(()->pc.setLocalDescription(new SDP(){
                    public void onSetSuccess(){ui(()->{
                        localSet=true;sendWhenComplete();
                        if(direct && !closed && answer!=null)
                            DirectGather.watch(main,pc,()->!closed && answer!=null,()->sendWhenComplete(true));
                    });}
                },description));
            }
        },new MediaConstraints());
    }
    private void sendWhenComplete(){sendWhenComplete(false);}
    private void sendWhenComplete(boolean snapshot){
        if(closed || answer==null || !localSet || (!snapshot && pc.iceGatheringState()!=PeerConnection.IceGatheringState.COMPLETE))return;
        SessionDescription local=pc.getLocalDescription();
        if(local==null || !PairingPolicy.videoOffer(local.description)){fail("No se pudo responder a la invitación.");return;}
        main.removeCallbacks(gatherTimeout);
        Consumer<String> send=answer;answer=null;
        if(!rendered)main.postDelayed(videoTimeout,30000);
        send.accept(local.description);
    }
    private abstract class SDP implements SdpObserver {
        public void onCreateSuccess(SessionDescription description){}
        public void onSetSuccess(){}
        public void onSetFailure(String reason){ui(()->fail("Formato de video incompatible."));}
        public void onCreateFailure(String reason){ui(()->fail("No se pudo negociar el video."));}
    }
    public void onFirstFrameRendered(){
        ui(()->{rendered=true;main.removeCallbacks(videoTimeout);updateAccess();});
    }
    public void onAddTrack(RtpReceiver receiver,MediaStream[] streams){
        MediaStreamTrack track=receiver.track();
        ui(()->{
            if(!(track instanceof VideoTrack) || video!=null){fail("Se esperaba solo una pantalla.");return;}
            video=(VideoTrack)track;video.addSink(screen);
        });
    }
    public void onIceGatheringChange(PeerConnection.IceGatheringState state){
        if(state==PeerConnection.IceGatheringState.COMPLETE)ui(this::sendWhenComplete);
    }
    public void onIceConnectionChange(PeerConnection.IceConnectionState state){
        ui(()->{
            switch(state){
                case CLOSED:case FAILED:fail("Finalizó la conexión de asistencia.");break;
                case DISCONNECTED:
                    gate.connected=false;gate.granted=false;updateAccess();
                    main.removeCallbacks(lostTimeout);main.postDelayed(lostTimeout,10000);
                    status.accept("Intentando recuperar la conexión…");break;
                case COMPLETED:case CONNECTED:
                    main.removeCallbacks(lostTimeout);
                    gate.connected=true;updateAccess();
                    if(!rendered)status.accept("Conectado · Esperando imagen…");break;
                default:break;
            }
        });
    }
    void peerControl(boolean advertised){
        if(advertised==gate.advertised || gate.declined)return;
        gate.advertised=advertised;
        if(!advertised){release();gate.granted=false;}
        updateAccess();
    }
    private boolean channelOpen(){
        return !closed && input!=null && input.state()==DataChannel.State.OPEN;
    }
    boolean authorized(){return gate.allowed(rendered,channelOpen());}
    boolean controlRequested(){return gate.advertised && !gate.declined;}
    private void updateAccess(){
        if(closed)return;
        boolean enabled=authorized();
        if(enabled!=previousAccess){
            previousAccess=enabled;
            stage.control(enabled);
            controls.accept(enabled);
        }
        if(rendered && gate.connected)
            status.accept(enabled?(touchOnly?"Control autorizado · Gestos de Android":"Asistencia activa · Control autorizado"):"Asistencia activa · Solo video");
    }
    void release(){
        if(channelOpen() && gate.granted)
            input.send(new DataChannel.Buffer(ByteBuffer.wrap("{\"type\":\"release\"}".getBytes(StandardCharsets.UTF_8)),false));
        stage.cancelGesture();
    }
    private void disableControl(){
        gate.declined=true;release();gate.granted=false;gate.advertised=false;
        updateAccess();
        if(input!=null)input.close();
    }
    public void onDataChannel(DataChannel channel){
        main.post(()->{
            if(closed || !gate.advertised || gate.declined || input!=null || !"kiwy-input-v1".equals(channel.label())){
                channel.close();channel.dispose();return;
            }
            input=channel;
            input.registerObserver(new DataChannel.Observer(){
                public void onBufferedAmountChange(long previous){}
                public void onStateChange(){
                    ui(()->{if(!channelOpen())gate.granted=false;updateAccess();});
                }
                public void onMessage(DataChannel.Buffer data){
                    if(data.binary || data.data.remaining()>256)return;
                    byte[] bytes=new byte[data.data.remaining()];data.data.get(bytes);
                    try{
                        JSONObject msg=new JSONObject(new String(bytes,StandardCharsets.UTF_8));
                        if(!"control".equals(msg.optString("type")))return;
                        boolean enable=Boolean.TRUE.equals(msg.opt("enabled"));
                        ui(()->{
                            gate.granted=enable && channelOpen() && gate.advertised && !gate.declined;
                            updateAccess();
                        });
                    }catch(org.json.JSONException ignored){}
                }
            });
            updateAccess();
        });
    }
    private static int unit(float n){return Math.round(Math.max(0,Math.min(1,n))*65535);}
    private static ByteBuffer packet(int length,int kind){
        return ByteBuffer.allocate(length).order(ByteOrder.LITTLE_ENDIAN).put((byte)kind).put((byte)0);
    }
    private void send(ByteBuffer bytes,boolean binary){
        if(!authorized())return;
        if(input.bufferedAmount()>65536 || !input.send(new DataChannel.Buffer(bytes,binary))){
            disableControl();
            status.accept("Control pausado por congestión. Continúas en solo video.");
        }
    }
    public void pointer(int kind,int button,float x,float y){
        if(!authorized() || (touchOnly && (button!=0 || kind==1)))return;
        ByteBuffer bytes=packet(kind==1?10:11,kind);
        if(kind!=1)bytes.put((byte)button);
        send(bytes.putShort((short)unit(x)).putShort((short)unit(y)).putInt(++sequence).flip(),true);
    }
    public void wheel(float dx,float dy,float x,float y){
        if(!authorized())return;
        send(packet(15,4).put((byte)3).putShort((short)unit(x)).putShort((short)unit(y)).putFloat(dx).putFloat(dy).flip(),true);
    }
    public void key(String code,int mods){
        if(touchOnly || !authorized())return;
        for(ByteBuffer bytes:Shortcut.chord(code,mods))send(bytes,true);
    }
    public void text(String value){
        if(touchOnly || !authorized())return;
        for(int i=0;i<value.length() && authorized();){
            int end=Math.min(i+256,value.length());
            if(end<value.length() && Character.isHighSurrogate(value.charAt(end-1)))end--;
            String message="{\"type\":\"text\",\"text\":"+JSONObject.quote(value.substring(i,end))+"}";
            send(ByteBuffer.wrap(message.getBytes(StandardCharsets.UTF_8)),false);
            i=end;
        }
    }
    public void onFrameResolutionChanged(int width,int height,int rotation){
        ui(()->stage.videoSize(rotation%180==0?width:height,rotation%180==0?height:width));
    }
    public void onSignalingChange(PeerConnection.SignalingState state){}
    public void onIceConnectionReceivingChange(boolean receiving){}
    public void onIceCandidate(IceCandidate candidate){}
    public void onIceCandidatesRemoved(IceCandidate[] candidates){}
    public void onAddStream(MediaStream stream){}
    public void onRemoveStream(MediaStream stream){}
    public void onRenegotiationNeeded(){}
    void close(){
        if(closed)return;
        gate.declined=true;release();stage.stop();
        closed=true;main.removeCallbacksAndMessages(null);answer=null;
        if(input!=null){input.unregisterObserver();input.close();input.dispose();input=null;}
        if(video!=null){video.removeSink(screen);video=null;}
        if(pc!=null){pc.dispose();pc=null;}
        if(egl!=null)screen.release();
        if(factory!=null){factory.dispose();factory=null;}
        if(egl!=null){egl.release();egl=null;}
        screen.setKeepScreenOn(false);
    }
}
