package dev.kiwy.remote;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import org.json.JSONObject;
import org.json.JSONArray;
import org.webrtc.*;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicBoolean;
import static dev.kiwy.remote.PairAPI.json;

/** The first peer is data-only. Neither peer can transfer until BOTH people approve. */
final class DirectLink implements PeerConnection.Observer,DataChannel.Observer {
    interface Listener {
        void present(String code,boolean invitation);
        void compare(String value);
        void verified();
        void incoming(JSONObject message);
        void failure(String text);
    }
    final boolean host,stun;
    private final Listener listener;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final AtomicInteger queued=new AtomicInteger();
    private final AtomicBoolean rejected=new AtomicBoolean();
    private PeerConnectionFactory factory;
    private PeerConnection pc;
    private DataChannel channel;
    private DirectCode invite,reply;
    private boolean snapshot;
    private boolean closed,localSet,imported,opened,mine,theirs,verified,exported;
    private long expires;
    private int retries;
    private boolean v2,fileGate,macPeer,batch;
    private Object videoV,fpsV;
    private final DirectParallelPolicy.Capabilities parallelPolicy=new DirectParallelPolicy.Capabilities();
    DirectVideoPolicy.Capabilities videoPolicy(){
        return DirectVideoPolicy.capabilities(ready(),host,videoV,fpsV);
    }
    boolean extendedFPS(){return videoPolicy().extended;}
    boolean videoSettings(){return videoPolicy().videoSettings();}
    boolean canRequestVideo(){return videoPolicy().canRequest;}
    boolean streaming(){return v2;}
    boolean parallel(){return ready() && parallelPolicy.parallel();}
    boolean canQueueTransferChunk(int inFlight){
        return ready() && channel!=null && channel.state()==DataChannel.State.OPEN &&
            channel.bufferedAmount()+(long)Math.max(0,inFlight)*65536L<=512L*1024L;
    }
    boolean macFileGate(){return ready() && !host && fileGate && macPeer;}
    boolean macBatch(){return macFileGate() && v2 && batch;}
    private final Runnable gatherTimeout=()->fail("No se obtuvieron rutas de red. Prueba sin STUN o cambia de red.");
    private final Runnable expiry=()->fail("Este código venció. Genera una nueva invitación.");

    private static final String LOST="Se perdió la conexión. Si tu red bloquea conexiones directas, prueba otra red.";
    private static final String INVALID="El código no es compatible o no corresponde a esta sesión.";
    DirectLink(boolean host,boolean stun,Listener listener){this.host=host;this.stun=stun;this.listener=listener;}
    JSONArray ice(){
        JSONArray servers=new JSONArray();
        if(stun)servers.put(json("url",DirectCode.STUN));
        return servers;
    }
    void start(Context context,String incoming){
        try{
            if(!host){invite=DirectCode.parse(incoming,null,DirectCode.now());deadline(invite.expires);}
            PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(context.getApplicationContext()).createInitializationOptions());
            factory=PeerConnectionFactory.builder().createPeerConnectionFactory();
            PeerConnection.RTCConfiguration cfg=new PeerConnection.RTCConfiguration(PairingViewer.servers(ice()));
            cfg.sdpSemantics=PeerConnection.SdpSemantics.UNIFIED_PLAN;
            cfg.continualGatheringPolicy=PeerConnection.ContinualGatheringPolicy.GATHER_ONCE;
            pc=factory.createPeerConnection(cfg,this);
            if(pc==null){fail("No se pudo iniciar WebRTC.");return;}
            pc.setAudioPlayout(false);pc.setAudioRecording(false);
            main.postDelayed(gatherTimeout,20000);
            if(host){
                DataChannel.Init init=new DataChannel.Init();init.ordered=true;
                attach(pc.createDataChannel(DirectCode.LABEL,init));
                if(!closed)pc.createOffer(new Local(),new MediaConstraints());
            }else remote(invite.sdp);
        }catch(IllegalArgumentException invalid){fail("Invitación no válida o vencida. Usa el código inicial K1O.");}
        catch(RuntimeException|LinkageError e){fail("WebRTC no está disponible. Revisa la red e inténtalo de nuevo.");}
    }
    boolean noPublicCandidate(){
        DirectCode own=host?invite:reply;
        return stun && own!=null && !own.sdp.contains(" typ srflx");
    }
    void accept(String code){
        if(!host || imported || closed || invite==null)return;
        try{reply=DirectCode.parse(code,invite,DirectCode.now());imported=true;remote(reply.sdp);}
        catch(RuntimeException e){fail(INVALID);}
    }
    private void deadline(long seconds){
        expires=seconds;
        main.postDelayed(expiry,Math.max(0,seconds*1000-System.currentTimeMillis()));
    }
    private void remote(String sdp){
        pc.setRemoteDescription(new SDP(){
            public void onSetSuccess(){ui(()->{
                if(!pc.getTransceivers().isEmpty()){fail(INVALID);return;}
                if(!host)pc.createAnswer(new Local(),new MediaConstraints());
            });}
        },new SessionDescription(host?SessionDescription.Type.ANSWER:SessionDescription.Type.OFFER,sdp));
    }
    private abstract class SDP implements SdpObserver {
        public void onCreateSuccess(SessionDescription s){}
        public void onSetSuccess(){}
        public void onSetFailure(String s){ui(()->fail(INVALID));}
        public void onCreateFailure(String s){ui(()->fail(INVALID));}
    }
    private final class Local extends SDP {
        public void onCreateSuccess(SessionDescription s){
            ui(()->pc.setLocalDescription(new SDP(){
                public void onSetSuccess(){ui(()->{
                    localSet=true;publish();
                    if(stun && !closed && !exported)DirectGather.watch(main,pc,()->!closed && !exported,()->{
                        snapshot=true;publish();
                    });
                });}
            },s));
        }
    }
    private void publish(){
        if(closed || exported || !localSet || (!snapshot && pc.iceGatheringState()!=PeerConnection.IceGatheringState.COMPLETE))return;
        String sdp=pc.getLocalDescription().description;
        if(!sdp.contains("a=candidate:") && retries++<8){main.postDelayed(this::publish,250);return;}
        try{
            DirectCode code=DirectCode.create(sdp,invite,DirectCode.now());
            exported=true;main.removeCallbacks(gatherTimeout);
            if(host){invite=code;deadline(invite.expires);}else reply=code;
            listener.present(code.code,host);checkOpen();
        }catch(IllegalArgumentException invalid){fail("No se pudo crear el código. Revisa tu conexión y vuelve a intentarlo.");}
    }
    private void ui(Runnable work){main.post(()->{if(!closed)work.run();});}
    private void attach(DataChannel data){
        if(data==null){fail(LOST);return;}
        if(closed || channel!=null || !DirectCode.LABEL.equals(data.label())){
            data.close();data.dispose();if(!closed)fail(INVALID);return;
        }
        channel=data;channel.registerObserver(this);checkOpen();
    }
    private void checkOpen(){
        if(closed || opened || channel==null || channel.state()!=DataChannel.State.OPEN || invite==null || reply==null)return;
        if(DirectCode.now()>=expires){expiry.run();return;}
        opened=true;
        String digits=DirectCode.compare(invite.code,reply.code);
        invite=reply=null;
        listener.compare(digits);
    }
    void confirm(){
        if(closed || !opened || mine)return;
        if(DirectCode.now()>=expires){expiry.run();return;}
        mine=true;
        if(write(json("t","ok","v",2,"fileGate",1,"batch",1,"videoV",1,"fpsV",1,"parallelV",1,"platform","android")))checkVerified();
    }
    private void checkVerified(){
        if(verified || !opened || !mine || !theirs || closed)return;
        if(DirectCode.now()>=expires){expiry.run();return;}
        verified=true;main.removeCallbacks(expiry);
        expires=0;parallelPolicy.onVerified();
        listener.verified();
    }
    void checkExpiry(){if(!verified && expires>0 && DirectCode.now()>=expires)expiry.run();}
    boolean ready(){return verified && !closed;}
    boolean send(JSONObject message){return ready() && write(message);}
    private boolean write(JSONObject object){
        if(closed || channel==null || channel.state()!=DataChannel.State.OPEN)return false;
        byte[] data=object.toString().replace("\\/","/").getBytes(StandardCharsets.UTF_8);
        if(data.length>65536 || channel.bufferedAmount()>1024*1024 ||
           !channel.send(new DataChannel.Buffer(ByteBuffer.wrap(data),false))){
            ui(()->fail("Conexión congestionada. Se canceló la transferencia."));return false;
        }
        return true;
    }
    private void read(byte[] bytes){
        try{
            String text=StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString();
            boolean scalar=DirectCode.flat(text);
            if(!scalar && (!macBatch() || !DirectCode.shape(text,true))){fail(INVALID);return;}
            JSONObject object=new JSONObject(text);
            if(!scalar && (!"batchAccept".equals(object.opt("t")) || object.optJSONArray("ids")==null)){
                fail(INVALID);return;
            }
            if("ok".equals(object.opt("t")) && opened){
                if(!theirs){
                    v2=Integer.valueOf(2).equals(object.opt("v"));
                    fileGate=Integer.valueOf(1).equals(object.opt("fileGate"));
                    batch=Integer.valueOf(1).equals(object.opt("batch"));
                    videoV=object.opt("videoV");
                    fpsV=object.opt("fpsV");
                    parallelPolicy.onPeerOk(v2,object.opt("parallelV"));
                    macPeer="macos".equals(object.opt("platform"));
                    theirs=true;checkVerified();
                }
                return;
            }
            if(!ready()){fail("Se recibió una acción sin autorización. Conexión cerrada.");return;}
            listener.incoming(object);
        }catch(Exception invalid){fail("Se recibió un mensaje no compatible.");}
    }
    private void fail(String reason){if(!closed){close();listener.failure(reason);}}
    void close(){
        if(closed)return;closed=true;invite=reply=null;parallelPolicy.reset();main.removeCallbacksAndMessages(null);
        if(channel!=null){channel.unregisterObserver();channel.close();channel.dispose();channel=null;}
        if(pc!=null){pc.dispose();pc=null;}
        if(factory!=null){factory.dispose();factory=null;}
    }
    public void onStateChange(){ui(()->{
        if(channel==null || channel.state()==DataChannel.State.CLOSED || channel.state()==DataChannel.State.CLOSING)fail(LOST);
        else checkOpen();
    });}
    public void onMessage(DataChannel.Buffer data){
        if(rejected.get())return;
        if(data.binary || data.data.remaining()>65536 || queued.incrementAndGet()>64){
            if(!rejected.compareAndSet(false,true))return;
            ui(()->fail("Mensaje directo no válido."));return;
        }
        byte[] bytes=new byte[data.data.remaining()];data.data.get(bytes);
        ui(()->{queued.decrementAndGet();checkOpen();if(!closed)read(bytes);});
    }
    public void onBufferedAmountChange(long n){}
    public void onDataChannel(DataChannel remote){
        main.post(()->{if(closed || host){remote.close();remote.dispose();if(!closed)fail(INVALID);}else attach(remote);});
    }
    public void onIceGatheringChange(PeerConnection.IceGatheringState s){
        if(s==PeerConnection.IceGatheringState.COMPLETE)ui(this::publish);
    }
    public void onIceConnectionChange(PeerConnection.IceConnectionState s){
        if(s==PeerConnection.IceConnectionState.DISCONNECTED || s==PeerConnection.IceConnectionState.FAILED ||
           s==PeerConnection.IceConnectionState.CLOSED)ui(()->fail(LOST));
    }
    public void onAddTrack(RtpReceiver r,MediaStream[] s){ui(()->fail(INVALID));}
    public void onAddStream(MediaStream s){ui(()->fail(INVALID));}
    public void onRemoveStream(MediaStream s){}
    public void onSignalingChange(PeerConnection.SignalingState s){}
    public void onIceConnectionReceivingChange(boolean connected){}
    public void onIceCandidate(IceCandidate c){}
    public void onIceCandidatesRemoved(IceCandidate[] c){}
    public void onRenegotiationNeeded(){}
}
